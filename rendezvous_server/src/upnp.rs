//! Apertura automatica della porta UDP sul router (port forwarding).
//!
//! Per usare il PC da fuori casa il server Rendez-Vous deve essere
//! raggiungibile da Internet, ma il router non sa che i pacchetti UDP diretti
//! alla porta 21116 vanno inoltrati a questo PC: normalmente bisogna
//! configurare il NAT a mano nel pannello del router.
//!
//! Qui lo facciamo da soli con i due protocolli standard supportati da quasi
//! tutti i router domestici:
//!
//!   1. **UPnP-IGD** — discovery SSDP (`M-SEARCH`) e poi `AddPortMapping`
//!      via SOAP sul servizio `WANIPConnection`/`WANPPPConnection`.
//!   2. **NAT-PMP / PCP** (RFC 6886) — richiesta binaria al gateway sulla
//!      porta 5351, usata dai router che non espongono UPnP.
//!
//! Tutto con la sola libreria standard: nessuna dipendenza esterna.

use std::io::{Read, Write};
use std::net::{Ipv4Addr, SocketAddr, SocketAddrV4, TcpStream, UdpSocket};
use std::time::Duration;

/// Timeout delle richieste HTTP verso il router.
const HTTP_TIMEOUT: Duration = Duration::from_secs(4);

/// Descrizione di un'apertura di porta riuscita.
#[derive(Debug, Clone)]
pub struct PortMapping {
    pub external_ip: Option<Ipv4Addr>,
    pub external_port: u16,
    /// "UPnP" oppure "NAT-PMP".
    pub method: &'static str,
}

/// Indirizzo IPv4 locale usato per uscire verso Internet (quello della scheda
/// collegata al router). Si ottiene "connettendo" un socket UDP: non viene
/// inviato alcun pacchetto, serve solo al sistema per scegliere la rotta.
pub fn local_ipv4() -> Option<Ipv4Addr> {
    let sock = UdpSocket::bind("0.0.0.0:0").ok()?;
    for probe in ["8.8.8.8:53", "1.1.1.1:53", "192.168.1.1:53"] {
        if sock.connect(probe).is_ok() {
            if let Ok(SocketAddr::V4(addr)) = sock.local_addr() {
                if !addr.ip().is_unspecified() && !addr.ip().is_loopback() {
                    return Some(*addr.ip());
                }
            }
        }
    }
    None
}

/// Tutti gli indirizzi IPv4 locali (LAN, VPN come Tailscale, virtuali).
/// Serve solo per suggerire al telefono un indirizzo alternativo quando la
/// porta pubblica non è raggiungibile.
pub fn local_ipv4s() -> Vec<Ipv4Addr> {
    let mut out: Vec<Ipv4Addr> = Vec::new();
    #[cfg(windows)]
    {
        use std::process::Command;
        if let Ok(output) = Command::new("powershell")
            .args([
                "-NoProfile",
                "-NonInteractive",
                "-Command",
                "(Get-NetIPAddress -AddressFamily IPv4).IPAddress",
            ])
            .output()
        {
            for line in String::from_utf8_lossy(&output.stdout).lines() {
                if let Ok(ip) = line.trim().parse::<Ipv4Addr>() {
                    if !ip.is_loopback() && !ip.is_link_local() && !out.contains(&ip) {
                        out.push(ip);
                    }
                }
            }
        }
    }
    if out.is_empty() {
        if let Some(ip) = local_ipv4() {
            out.push(ip);
        }
    }
    out
}

/// Vero se l'indirizzo appartiene allo spazio condiviso del Carrier-Grade NAT
/// (RFC 6598, 100.64.0.0/10): in quel caso il provider mette un secondo NAT
/// davanti al router e nessun port forwarding può rendere il PC raggiungibile.
pub fn is_cgnat(ip: Ipv4Addr) -> bool {
    let o = ip.octets();
    o[0] == 100 && (64..=127).contains(&o[1])
}

/// Apre la porta UDP sul router. Prova UPnP e poi NAT-PMP.
pub fn open_udp_port(
    local_port: u16,
    external_port: u16,
    lease_secs: u32,
    gateway: Option<Ipv4Addr>,
    verbose: bool,
) -> Option<PortMapping> {
    let local_ip = local_ipv4()?;
    if verbose {
        println!(
            "[UPNP] PC locale {}: provo ad aprire UDP {} sul router...",
            local_ip, external_port
        );
    }

    if let Some(mapping) = try_upnp(local_ip, local_port, external_port, lease_secs, verbose) {
        return Some(mapping);
    }
    if verbose {
        println!("[UPNP] UPnP non disponibile, provo NAT-PMP/PCP...");
    }

    for gw in gateway_candidates(gateway, local_ip) {
        if let Some(ip) = natpmp_map(gw, local_port, external_port, lease_secs.max(3600)) {
            return Some(PortMapping {
                external_ip: Some(ip),
                external_port,
                method: "NAT-PMP",
            });
        }
        if verbose {
            println!("[UPNP] Nessuna risposta NAT-PMP da {}", gw);
        }
    }

    None
}

/// Rimuove il mapping UPnP (DeletePortMapping). Ritorna `true` solo se il
/// router conferma (status 200); con NAT-PMP il mapping scade col lease.
pub fn close_udp_port(external_port: u16) -> bool {
    let Some((service_type, control_url)) = upnp_find_wan_service(false) else {
        return false;
    };
    let body = soap_delete_body(&service_type, external_port);
    soap_call(&control_url, &service_type, "DeletePortMapping", &body)
        .map(|(status, _)| status == 200)
        .unwrap_or(false)
}

// ---------------------------------------------------------------------------
// Gateway
// ---------------------------------------------------------------------------

/// Gateway predefinito del sistema (indirizzo del router).
///
/// Non possiamo assumere x.y.z.1: molti router (Fastweb Fastgate compreso)
/// usano x.y.z.254, e sbagliare indirizzo significa non riuscire ad aprire la
/// porta. `GetBestRoute` ci dà esattamente il next-hop usato per Internet.
#[cfg(windows)]
pub fn default_gateway() -> Option<Ipv4Addr> {
    #[repr(C)]
    struct MibIpForwardRow {
        dest: u32,
        mask: u32,
        policy: u32,
        next_hop: u32,
        if_index: u32,
        ftype: u32,
        proto: u32,
        age: u32,
        next_hop_as: u32,
        metric1: u32,
        metric2: u32,
        metric3: u32,
        metric4: u32,
        metric5: u32,
    }

    #[link(name = "iphlpapi")]
    extern "system" {
        fn GetBestRoute(dest_addr: u32, source_addr: u32, best_route: *mut MibIpForwardRow) -> u32;
    }

    let dest = u32::from_be_bytes([8, 8, 8, 8]);
    let mut row = MibIpForwardRow {
        dest: 0,
        mask: 0,
        policy: 0,
        next_hop: 0,
        if_index: 0,
        ftype: 0,
        proto: 0,
        age: 0,
        next_hop_as: 0,
        metric1: 0,
        metric2: 0,
        metric3: 0,
        metric4: 0,
        metric5: 0,
    };
    let rc = unsafe { GetBestRoute(dest, 0, &mut row) };
    if rc != 0 || row.next_hop == 0 {
        return None;
    }
    // Il campo è un DWORD in ordine di rete: i byte in memoria sono già
    // nell'ordine giusto (0xC0 0xA8 0x01 0xFE -> 192.168.1.254).
    let ip = Ipv4Addr::from(row.next_hop.to_ne_bytes());
    if ip.is_unspecified() || ip.is_loopback() {
        return None;
    }
    Some(ip)
}

#[cfg(not(windows))]
pub fn default_gateway() -> Option<Ipv4Addr> {
    None
}

/// Candidati gateway da provare per NAT-PMP, in ordine di probabilità.
fn gateway_candidates(explicit: Option<Ipv4Addr>, local_ip: Ipv4Addr) -> Vec<Ipv4Addr> {
    let mut candidates: Vec<Ipv4Addr> = Vec::new();
    if let Some(gw) = explicit {
        candidates.push(gw);
    }
    if let Some(gw) = default_gateway() {
        if !candidates.contains(&gw) {
            candidates.push(gw);
        }
    }
    let o = local_ip.octets();
    for last in [1u8, 254u8] {
        let candidate = Ipv4Addr::new(o[0], o[1], o[2], last);
        if !candidates.contains(&candidate) {
            candidates.push(candidate);
        }
    }
    candidates
}

// ---------------------------------------------------------------------------
// UPnP-IGD
// ---------------------------------------------------------------------------

/// Discovery SSDP: restituisce gli URL delle descrizioni trovate sulla rete.
fn upnp_discover(verbose: bool) -> Vec<String> {
    let mut locations: Vec<String> = Vec::new();
    let sock = match UdpSocket::bind(SocketAddrV4::new(Ipv4Addr::UNSPECIFIED, 0)) {
        Ok(s) => s,
        Err(_) => return locations,
    };
    let _ = sock.set_read_timeout(Some(Duration::from_millis(900)));
    let target = SocketAddrV4::new(Ipv4Addr::new(239, 255, 255, 250), 1900);

    let searches = [
        "urn:schemas-upnp-org:device:InternetGatewayDevice:1",
        "urn:schemas-upnp-org:service:WANIPConnection:1",
        "upnp:rootdevice",
    ];
    let mut buf = [0u8; 4096];
    for st in searches {
        let msg = format!(
            "M-SEARCH * HTTP/1.1\r\n\
             HOST: 239.255.255.250:1900\r\n\
             MAN: \"ssdp:discover\"\r\n\
             MX: 2\r\n\
             ST: {}\r\n\
             USER-AGENT: Windows/10 UPnP/1.1 InfinityRemote/1.1\r\n\r\n",
            st
        );
        let _ = sock.send_to(msg.as_bytes(), target);
        let deadline = std::time::Instant::now() + Duration::from_millis(1200);
        while std::time::Instant::now() < deadline {
            match sock.recv_from(&mut buf) {
                Ok((len, _)) => {
                    let text = String::from_utf8_lossy(&buf[..len]).to_string();
                    if let Some(loc) = header_value(&text, "location") {
                        if !locations.iter().any(|l| l.eq_ignore_ascii_case(&loc)) {
                            if verbose {
                                println!("[UPNP] Gateway trovato: {}", loc);
                            }
                            locations.push(loc);
                        }
                    }
                }
                Err(_) => break,
            }
        }
        if !locations.is_empty() {
            break;
        }
    }
    locations
}

/// Legge il valore di un header HTTP (case-insensitive).
fn header_value(text: &str, name: &str) -> Option<String> {
    for line in text.lines() {
        if let Some((k, v)) = line.split_once(':') {
            if k.trim().eq_ignore_ascii_case(name) {
                return Some(v.trim().to_string());
            }
        }
    }
    None
}

/// Cerca il servizio WANIPConnection/WANPPPConnection nella descrizione XML.
/// Restituisce `(serviceType, controlURL)`.
fn upnp_find_wan_service(verbose: bool) -> Option<(String, String)> {
    let locations = upnp_discover(verbose);
    for location in locations {
        let (status, xml) = match http_get(&location) {
            Some(r) => r,
            None => continue,
        };
        if status != 200 || xml.is_empty() {
            continue;
        }
        // Ogni <service>...</service> descrive un servizio: cerchiamo quello
        // che gestisce le connessioni WAN (WANIPConnection o WANPPPConnection).
        let lower = xml.to_ascii_lowercase();
        let candidates = [
            "wanipconnection:1",
            "wanipconnection:2",
            "wanpppconnection:1",
        ];
        let mut search_from = 0usize;
        while let Some(rel) = lower[search_from..].find("<service>") {
            let start = search_from + rel;
            let end = match lower[start..].find("</service>") {
                Some(e) => start + e + "</service>".len(),
                None => break,
            };
            let block = &xml[start..end];
            let block_lower = block.to_ascii_lowercase();
            if candidates.iter().any(|c| block_lower.contains(c)) {
                if let (Some(service_type), Some(control_url)) = (
                    tag_value(block, "serviceType"),
                    tag_value(block, "controlURL"),
                ) {
                    let control_url = resolve_url(&location, &control_url);
                    return Some((service_type, control_url));
                }
            }
            search_from = end;
        }
    }
    None
}

/// Estrae il contenuto del primo tag `<tag>...</tag>` (case-insensitive).
fn tag_value(xml: &str, tag: &str) -> Option<String> {
    let lower = xml.to_ascii_lowercase();
    let open = format!("<{}", tag.to_ascii_lowercase());
    let close = format!("</{}>", tag.to_ascii_lowercase());
    let start = lower.find(&open)?;
    let after_open = lower[start..].find('>')? + start + 1;
    let end = lower[after_open..].find(&close)? + after_open;
    Some(xml[after_open..end].trim().to_string())
}

/// Risolve un controlURL relativo rispetto all'URL della descrizione.
fn resolve_url(base: &str, relative: &str) -> String {
    if relative.starts_with("http://") || relative.starts_with("https://") {
        return relative.to_string();
    }
    let (host, port, _) = match parse_url(base) {
        Some(v) => v,
        None => return relative.to_string(),
    };
    let path = if relative.starts_with('/') {
        relative.to_string()
    } else {
        let dir_end = base.rfind('/').map(|i| i + 1).unwrap_or(base.len());
        format!("{}{}", &base[..dir_end], relative)
    };
    format!("http://{}:{}{}", host, port, path)
}

/// Costruisce il body SOAP per AddPortMapping.
fn soap_add_port_mapping_body(
    service_type: &str,
    internal_client: &str,
    external_port: u16,
    internal_port: u16,
    description: &str,
    lease_secs: u32,
) -> String {
    format!(
        "<?xml version=\"1.0\"?>\
         <s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" \
         s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\">\
         <s:Body>\
         <u:AddPortMapping xmlns:u=\"{st}\">\
         <NewRemoteHost></NewRemoteHost>\
         <NewExternalPort>{ep}</NewExternalPort>\
         <NewProtocol>UDP</NewProtocol>\
         <NewInternalPort>{ip}</NewInternalPort>\
         <NewInternalClient>{ic}</NewInternalClient>\
         <NewEnabled>1</NewEnabled>\
         <NewPortMappingDescription>{desc}</NewPortMappingDescription>\
         <NewLeaseDuration>{lease}</NewLeaseDuration>\
         </u:AddPortMapping>\
         </s:Body></s:Envelope>",
        st = service_type,
        ep = external_port,
        ip = internal_port,
        ic = internal_client,
        desc = description,
        lease = lease_secs,
    )
}

fn soap_delete_body(service_type: &str, external_port: u16) -> String {
    format!(
        "<?xml version=\"1.0\"?>\
         <s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" \
         s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\">\
         <s:Body><u:DeletePortMapping xmlns:u=\"{st}\">\
         <NewRemoteHost></NewRemoteHost>\
         <NewExternalPort>{ep}</NewExternalPort>\
         <NewProtocol>UDP</NewProtocol>\
         </u:DeletePortMapping></s:Body></s:Envelope>",
        st = service_type,
        ep = external_port,
    )
}

/// Chiamata SOAP generica. Restituisce `(status, body)`.
fn soap_call(url: &str, service_type: &str, action: &str, body: &str) -> Option<(u16, String)> {
    let soap_action = format!("\"{}#{}\"", service_type, action);
    http_request(
        "POST",
        url,
        &[
            ("Content-Type", "text/xml; charset=\"utf-8\""),
            ("SOAPAction", &soap_action),
            ("Connection", "close"),
        ],
        Some(body),
    )
}

/// Prova ad aprire la porta con UPnP-IGD.
fn try_upnp(
    local_ip: Ipv4Addr,
    local_port: u16,
    external_port: u16,
    lease_secs: u32,
    verbose: bool,
) -> Option<PortMapping> {
    let (service_type, control_url) = upnp_find_wan_service(verbose)?;

    let body = soap_add_port_mapping_body(
        &service_type,
        &local_ip.to_string(),
        external_port,
        local_port,
        "InfinityRemote",
        lease_secs,
    );
    let mut ok = soap_call(&control_url, &service_type, "AddPortMapping", &body)
        .map(|(status, _)| status == 200)
        .unwrap_or(false);

    if !ok {
        // Alcuni router rifiutano se esiste già un mapping sulla stessa porta
        // (errore 718): lo rimuoviamo e riproviamo.
        let del = soap_delete_body(&service_type, external_port);
        let _ = soap_call(&control_url, &service_type, "DeletePortMapping", &del);
        ok = soap_call(&control_url, &service_type, "AddPortMapping", &body)
            .map(|(status, _)| status == 200)
            .unwrap_or(false);
    }
    if !ok {
        if verbose {
            println!(
                "[UPNP] Il router ha rifiutato AddPortMapping su {}",
                control_url
            );
        }
        return None;
    }

    // Chiediamo al router qual è il suo IP pubblico, così possiamo mostrarlo.
    let external_ip = soap_call(
        &control_url,
        &service_type,
        "GetExternalIPAddress",
        &format!(
            "<?xml version=\"1.0\"?>\
             <s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" \
             s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\">\
             <s:Body><u:GetExternalIPAddress xmlns:u=\"{}\"></u:GetExternalIPAddress>\
             </s:Body></s:Envelope>",
            service_type
        ),
    )
    .and_then(|(status, body)| {
        if status != 200 {
            return None;
        }
        let value = tag_value(&body, "NewExternalIPAddress")?;
        value.parse::<Ipv4Addr>().ok()
    });

    Some(PortMapping {
        external_ip,
        external_port,
        method: "UPnP",
    })
}

// ---------------------------------------------------------------------------
// NAT-PMP (RFC 6886)
// ---------------------------------------------------------------------------

/// Chiede al gateway di mappare la porta UDP. Restituisce l'IP pubblico.
fn natpmp_map(
    gateway: Ipv4Addr,
    local_port: u16,
    external_port: u16,
    lifetime_secs: u32,
) -> Option<Ipv4Addr> {
    let sock = UdpSocket::bind(SocketAddrV4::new(Ipv4Addr::UNSPECIFIED, 0)).ok()?;
    let _ = sock.set_read_timeout(Some(Duration::from_millis(300)));
    let target = SocketAddrV4::new(gateway, 5351);

    // 1. Indirizzo pubblico del router (op 0).
    let mut external_ip = None;
    let request = [0u8, 0u8];
    let mut buf = [0u8; 32];
    for attempt in 0..3 {
        let _ = sock.send_to(&request, target);
        std::thread::sleep(Duration::from_millis(250 * (attempt + 1)));
        if let Ok((len, _)) = sock.recv_from(&mut buf) {
            if len >= 12 && buf[0] == 0 && buf[1] == 128 {
                let code = u16::from_be_bytes([buf[2], buf[3]]);
                if code == 0 {
                    external_ip = Some(Ipv4Addr::new(buf[8], buf[9], buf[10], buf[11]));
                    break;
                }
            }
        }
    }

    // 2. Mapping UDP (op 1 = UDP, op 2 = TCP).
    let mut request = [0u8; 12];
    request[1] = 1;
    request[4..6].copy_from_slice(&local_port.to_be_bytes());
    request[6..8].copy_from_slice(&external_port.to_be_bytes());
    request[8..12].copy_from_slice(&lifetime_secs.to_be_bytes());
    for attempt in 0..3 {
        let _ = sock.send_to(&request, target);
        std::thread::sleep(Duration::from_millis(250 * (attempt + 1)));
        if let Ok((len, _)) = sock.recv_from(&mut buf) {
            if len >= 16 && buf[0] == 0 && buf[1] == 129 {
                let code = u16::from_be_bytes([buf[2], buf[3]]);
                if code == 0 {
                    return external_ip;
                }
            }
        }
    }
    None
}

// ---------------------------------------------------------------------------
// Mini client HTTP (std only)
// ---------------------------------------------------------------------------

/// Estrae `(host, porta, path)` da un URL http://.
fn parse_url(url: &str) -> Option<(String, u16, String)> {
    let rest = url.strip_prefix("http://")?;
    let (authority, path) = match rest.find('/') {
        Some(i) => (&rest[..i], &rest[i..]),
        None => (rest, "/"),
    };
    let (host, port) = match authority.rsplit_once(':') {
        Some((h, p)) => (h.to_string(), p.parse::<u16>().ok()?),
        None => (authority.to_string(), 80u16),
    };
    if host.is_empty() {
        return None;
    }
    Some((host, port, path.to_string()))
}

fn http_get(url: &str) -> Option<(u16, String)> {
    http_request("GET", url, &[("Connection", "close")], None)
}

fn http_request(
    method: &str,
    url: &str,
    headers: &[(&str, &str)],
    body: Option<&str>,
) -> Option<(u16, String)> {
    let (host, port, path) = parse_url(url)?;
    let mut stream =
        TcpStream::connect_timeout(&format!("{}:{}", host, port).parse().ok()?, HTTP_TIMEOUT)
            .ok()?;
    let _ = stream.set_read_timeout(Some(HTTP_TIMEOUT));
    let _ = stream.set_write_timeout(Some(HTTP_TIMEOUT));

    let body_bytes = body.unwrap_or("").as_bytes();
    let mut request = format!(
        "{} {} HTTP/1.1\r\nHost: {}:{}\r\nUser-Agent: InfinityRemote/1.1 UPnP/1.1\r\n",
        method, path, host, port
    );
    for (k, v) in headers {
        request.push_str(&format!("{}: {}\r\n", k, v));
    }
    request.push_str(&format!("Content-Length: {}\r\n\r\n", body_bytes.len()));
    let mut payload = request.into_bytes();
    payload.extend_from_slice(body_bytes);
    stream.write_all(&payload).ok()?;

    let mut raw = Vec::with_capacity(8192);
    let mut chunk = [0u8; 4096];
    loop {
        match stream.read(&mut chunk) {
            Ok(0) => break,
            Ok(n) => {
                raw.extend_from_slice(&chunk[..n]);
                if raw.len() > 256 * 1024 {
                    break;
                }
            }
            Err(_) => break,
        }
    }
    if raw.is_empty() {
        return None;
    }

    let text = String::from_utf8_lossy(&raw).to_string();
    let (head, rest) = match text.find("\r\n\r\n") {
        Some(i) => (&text[..i], &text[i + 4..]),
        None => (text.as_str(), ""),
    };
    let status = head
        .lines()
        .next()
        .and_then(|line| line.split_whitespace().nth(1))
        .and_then(|c| c.parse::<u16>().ok())?;

    let body_text = if head
        .to_ascii_lowercase()
        .contains("transfer-encoding: chunked")
    {
        decode_chunked(rest)
    } else {
        rest.to_string()
    };
    Some((status, body_text))
}

fn decode_chunked(input: &str) -> String {
    let mut out = String::new();
    let bytes = input.as_bytes();
    let mut pos = 0usize;
    while pos < bytes.len() {
        let line_end = match input[pos..].find("\r\n") {
            Some(i) => pos + i,
            None => break,
        };
        let size_str = input[pos..line_end].trim();
        let size = match usize::from_str_radix(size_str.split(';').next().unwrap_or(""), 16) {
            Ok(v) => v,
            Err(_) => break,
        };
        if size == 0 {
            break;
        }
        let start = line_end + 2;
        let end = (start + size).min(bytes.len());
        out.push_str(&input[start..end]);
        pos = end + 2;
    }
    out
}

// ---------------------------------------------------------------------------
// Verifica di raggiungibilità dall'esterno (STUN)
// ---------------------------------------------------------------------------

/// Esito della verifica "il PC è raggiungibile da fuori casa?".
pub struct WanDiagnosis {
    /// Indirizzo con cui Internet ci vede.
    pub public_ip: Option<Ipv4Addr>,
    /// Porta con cui Internet ci vede sulla nostra porta di ascolto.
    pub public_port: Option<u16>,
    /// Vero se la porta di ascolto è raggiungibile da Internet così com'è.
    pub reachable: bool,
    /// Vero se il router riporta un indirizzo del NAT dell'operatore.
    pub carrier_nat: bool,
}

impl WanDiagnosis {
    /// Indirizzi di VPN mesh (Tailscale) presenti sulla macchina.
    fn vpn_endpoints(&self, local_port: u16) -> Vec<String> {
        local_ipv4s()
            .into_iter()
            .filter(|ip| is_cgnat(*ip))
            .map(|ip| format!("{}:{}", ip, local_port))
            .collect()
    }

    /// Riepilogo leggibile con le istruzioni operative.
    pub fn report(&self, local_port: u16) -> String {
        let mut out = String::new();
        let vpn = self.vpn_endpoints(local_port);
        match (self.public_ip, self.public_port) {
            (Some(ip), Some(port)) => {
                out.push_str(&format!(
                    "  Visibile da Internet : {}:{} (porta locale {})\n",
                    ip, port, local_port
                ));
            }
            _ => {
                out.push_str("  Visibile da Internet : non determinabile (nessuna risposta STUN)\n")
            }
        }
        if self.reachable {
            out.push_str(&format!(
                "  Accesso da fuori    : ATTIVO -> dal telefono usa {}:{}\n",
                self.public_ip
                    .map(|i| i.to_string())
                    .unwrap_or_else(|| "<ip>".into()),
                local_port
            ));
        } else if !vpn.is_empty() {
            // C'è una VPN mesh attiva: è la strada che funziona subito, senza
            // port forwarding e senza toccare il provider.
            out.push_str("  Accesso da fuori    : VIA VPN MESH (nessun port forwarding)\n");
            out.push_str(&format!(
                "      Nel telefono, campo Server, metti: {}\n",
                vpn.join("  oppure  ")
            ));
            out.push_str(
                "      Serve la stessa VPN attiva e con lo stesso account sul telefono.\n",
            );
            if self.carrier_nat {
                out.push_str(
                    "      (la porta pubblica resta bloccata dal provider: senza VPN\n\
                     \x20      servirebbe un IP pubblico) \n",
                );
            }
        } else if self.carrier_nat {
            out.push_str(
                "  Accesso da fuori    : BLOCCATO dal provider (CGNAT)\n\
                 \x20     Il router ha aperto la porta, ma l'operatore mette un\n\
                 \x20     secondo NAT che riscrive la porta: dall'esterno il PC\n\
                 \x20     non è raggiungibile. Soluzioni:\n\
                 \x20       1) chiedere al provider un IP pubblico (Fastweb: \"IP\n\
                 \x20          pubblico\") e riavviare questo server;\n\
                 \x20       2) eseguire questo stesso server su un PC/VPS con IP\n\
                 \x20          pubblico (il telefono e il PC host si collegano\n\
                 \x20          entrambi in uscita, quindi il CGNAT non conta);\n\
                 \x20       3) usare una VPN mesh (es. Tailscale) su PC e telefono\n\
                 \x20          e digitare nel telefono l'IP 100.x del PC.\n",
            );
        } else {
            out.push_str(
                "  Accesso da fuori    : non ancora attivo\n\
                 \x20     La porta del router non risulta mappata: abilita UPnP nel\n\
                 \x20     router oppure aggiungi a mano una regola Port Forwarding\n\
                 \x20     UDP verso l'IP del PC.\n",
            );
        }
        out
    }
}

/// Verifica con STUN come il PC appare da Internet sulla porta indicata.
///
/// Va eseguita *prima* di aprire il socket del server, perché la porta deve
/// essere libera. Il risultato è la prova definitiva: se la porta osservata
/// dall'esterno è diversa da quella locale, un NAT intermedio la sta
/// riscrivendo e nessun port forwarding può funzionare.
pub fn diagnose(
    local_port: u16,
    external_port: u16,
    mapped_external: Option<Ipv4Addr>,
) -> WanDiagnosis {
    let carrier_nat = mapped_external
        .map(|ip| ip.is_private() || is_cgnat(ip) || ip.is_loopback())
        .unwrap_or(false);

    let sock = match UdpSocket::bind(SocketAddrV4::new(Ipv4Addr::UNSPECIFIED, local_port)) {
        Ok(s) => s,
        // Porta occupata: proviamo comunque da una porta effimera, ma il
        // risultato sulla porta reale non sarebbe valido.
        Err(_) => {
            return WanDiagnosis {
                public_ip: None,
                public_port: None,
                reachable: false,
                carrier_nat,
            }
        }
    };
    let _ = sock.set_read_timeout(Some(Duration::from_millis(1200)));

    let servers = [
        ("stun.l.google.com", 19302u16),
        ("stun1.l.google.com", 19302u16),
        ("stun.cloudflare.com", 3478u16),
    ];
    let mut observed: Option<(Ipv4Addr, u16)> = None;
    for (name, port) in servers {
        let addr = match resolve_v4(name, port) {
            Some(a) => a,
            None => continue,
        };
        if let Some(found) = stun_binding(&sock, addr) {
            observed = Some(found);
            break;
        }
    }

    match observed {
        Some((ip, port)) => WanDiagnosis {
            public_ip: Some(ip),
            public_port: Some(port),
            reachable: port == external_port && !ip.is_private() && !is_cgnat(ip),
            carrier_nat: carrier_nat || is_cgnat(ip),
        },
        None => WanDiagnosis {
            public_ip: None,
            public_port: None,
            reachable: false,
            carrier_nat,
        },
    }
}

/// Risolve un nome host in un indirizzo IPv4.
fn resolve_v4(host: &str, port: u16) -> Option<SocketAddr> {
    use std::net::ToSocketAddrs;
    (host, port).to_socket_addrs().ok()?.find(|a| a.is_ipv4())
}

/// Binding request STUN (RFC 5389) sul socket indicato.
fn stun_binding(sock: &UdpSocket, server: SocketAddr) -> Option<(Ipv4Addr, u16)> {
    let mut request = Vec::with_capacity(20);
    request.extend_from_slice(&0x0001u16.to_be_bytes()); // Binding Request
    request.extend_from_slice(&0u16.to_be_bytes()); // length
    request.extend_from_slice(&0x2112A442u32.to_be_bytes()); // magic cookie
                                                             // Transaction ID: 12 byte pseudocasuali (basta che siano vari).
    let seed = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_nanos() as u64)
        .unwrap_or(0x1234_5678);
    let seed_bytes = seed.to_le_bytes();
    for i in 0..12 {
        request.push(seed_bytes[i % 8] ^ (i as u8).wrapping_mul(37));
    }

    let mut buf = [0u8; 1024];
    for _ in 0..2 {
        if sock.send_to(&request, server).is_err() {
            return None;
        }
        match sock.recv_from(&mut buf) {
            Ok((len, _)) if len >= 20 => {
                let msg_len = u16::from_be_bytes([buf[2], buf[3]]) as usize;
                let end = (20 + msg_len).min(len);
                let mut pos = 20usize;
                let mut mapped: Option<(Ipv4Addr, u16)> = None;
                while pos + 4 <= end {
                    let atype = u16::from_be_bytes([buf[pos], buf[pos + 1]]);
                    let alen = u16::from_be_bytes([buf[pos + 2], buf[pos + 3]]) as usize;
                    let vstart = pos + 4;
                    let vend = vstart + alen;
                    if vend > end {
                        break;
                    }
                    if atype == 0x0020 && alen >= 8 && buf[vstart + 1] == 0x01 {
                        // XOR-MAPPED-ADDRESS
                        let xport = u16::from_be_bytes([buf[vstart + 2], buf[vstart + 3]]) ^ 0x2112;
                        let raw = u32::from_be_bytes([
                            buf[vstart + 4],
                            buf[vstart + 5],
                            buf[vstart + 6],
                            buf[vstart + 7],
                        ]) ^ 0x2112A442;
                        mapped = Some((Ipv4Addr::from(raw.to_be_bytes()), xport));
                    } else if atype == 0x0001 && alen >= 8 && mapped.is_none() {
                        // MAPPED-ADDRESS (server più vecchi)
                        let port = u16::from_be_bytes([buf[vstart + 2], buf[vstart + 3]]);
                        let ip = Ipv4Addr::new(
                            buf[vstart + 4],
                            buf[vstart + 5],
                            buf[vstart + 6],
                            buf[vstart + 7],
                        );
                        mapped = Some((ip, port));
                    }
                    pos = vend + ((4 - (alen % 4)) % 4);
                }
                if mapped.is_some() {
                    return mapped;
                }
            }
            _ => continue,
        }
    }
    None
}

/// Thread che mantiene viva l'apertura della porta: alcuni router assegnano un
/// lease limitato e senza rinnovo il mapping scadrebbe, lasciando il server
/// irraggiungibile da fuori casa dopo qualche minuto.
pub fn spawn_keeper(
    local_port: u16,
    external_port: u16,
    lease_secs: u32,
    gateway: Option<Ipv4Addr>,
    verbose: bool,
    reachable: bool,
) {
    std::thread::spawn(move || {
        // Stato per parlare solo ai cambi: None = mai riuscito, Some = aperto.
        let mut is_open: Option<bool> = None;
        loop {
            let mapping = open_udp_port(local_port, external_port, lease_secs, gateway, verbose);
            match mapping {
                Some(m) => {
                    let ip = m
                        .external_ip
                        .map(|i| i.to_string())
                        .unwrap_or_else(|| "<IP pubblico non disponibile>".to_string());
                    if is_open == Some(false) {
                        println!(
                            "[UPNP] Rinnovo del mapping UDP {} recuperato ({}).",
                            m.external_port, m.method
                        );
                    }
                    if is_open != Some(true) {
                        println!(
                            "[UPNP] Porta UDP {} aperta sul router ({}).",
                            m.external_port, m.method
                        );
                        if m.external_ip.is_some() {
                            if reachable {
                                println!("[UPNP] IP pubblico: {}", ip);
                                println!(
                                    "[UPNP] Dal telefono, fuori casa, usa: {}:{}",
                                    ip, m.external_port
                                );
                            } else {
                                // Dire al telefono di usare questo indirizzo
                                // sarebbe fuorviante: è il NAT del provider a
                                // riscrivere la porta.
                                println!(
                                    "[UPNP] Il router riporta l'IP {}, ma il provider usa CGNAT: \
                                     vedi il riepilogo qui sopra.",
                                    ip
                                );
                            }
                        }
                    }
                    is_open = Some(true);
                }
                None => {
                    match is_open {
                        None => println!(
                            "[UPNP] Port forwarding automatico non riuscito: apri la porta UDP {} \
                             a mano nel pannello del router (Port Forwarding -> IP locale) \
                             oppure abilita UPnP nel router.",
                            external_port
                        ),
                        Some(true) => println!(
                            "[UPNP] Rinnovo del mapping UDP {} non riuscito: la porta potrebbe non \
                             essere più raggiungibile da fuori casa. Riprovo tra poco.",
                            external_port
                        ),
                        Some(false) => {}
                    }
                    is_open = Some(false);
                }
            }
            // Rinnovo: metà del lease (lease minimo 60 s; 0 = permanente, 20 minuti).
            let sleep_secs = if lease_secs == 0 {
                1200
            } else {
                (lease_secs / 2).max(60)
            };
            std::thread::sleep(Duration::from_secs(sleep_secs as u64));
        }
    });
}
