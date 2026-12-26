mod protocol;
mod registry;
mod upnp;

use protocol::{
    encode_packet, encode_packet_version, format_device_id, parse_packet_versioned, Packet,
    PunchRole, LEGACY_PROTOCOL_VERSION, MAX_PACKET_SIZE, PROTOCOL_VERSION,
};
use registry::{CloseOutcome, PeerRegistry, RelayCheck};
use std::env;
use std::io::ErrorKind;
use std::net::{Ipv4Addr, SocketAddr, SocketAddrV4, UdpSocket};
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

struct ServerConfig {
    bind_ip: String,
    port: u16,
    db_path: PathBuf,
    stats_interval_secs: u64,
    /// Apre la porta UDP sul router (UPnP/NAT-PMP) per l'uso da fuori casa.
    /// Predefinito: falso (modalità LAN, nessuna richiesta al router).
    auto_port_forward: bool,
    /// Porta pubblica sul router (default: la stessa di ascolto).
    external_port: u16,
    /// Durata (finita) del mapping richiesto al router.
    upnp_lease_secs: u32,
    /// Gateway da usare per NAT-PMP (default: dedotto).
    gateway: Option<Ipv4Addr>,
}

/// Durata predefinita del mapping UPnP/NAT-PMP: 1 ora, rinnovata a metà.
const DEFAULT_UPNP_LEASE_SECS: u32 = 3600;
/// Durata minima accettata: un lease 0 (permanente) non è permesso.
const MIN_UPNP_LEASE_SECS: u32 = 60;

impl ServerConfig {
    fn from_args() -> Self {
        match Self::from_args_with(env::args().skip(1).collect()) {
            Ok(cfg) => cfg,
            Err(msg) => {
                eprintln!("ERRORE: {}", msg);
                eprintln!("Usa --help per l'elenco delle opzioni.");
                std::process::exit(2);
            }
        }
    }

    fn from_args_with(args: Vec<String>) -> Result<Self, String> {
        let mut bind_ip = env::var("RENDEZVOUS_BIND").unwrap_or_else(|_| "0.0.0.0".to_string());
        let mut port: u16 = env::var("RENDEZVOUS_PORT")
            .ok()
            .and_then(|v| v.parse().ok())
            .unwrap_or(21116);
        let default_db = if cfg!(windows) {
            let base = env::var("ProgramData").unwrap_or_else(|_| "C:\\ProgramData".to_string());
            PathBuf::from(base)
                .join("InfinityRemote")
                .join("rendezvous_registry.tsv")
        } else {
            PathBuf::from("rendezvous_registry.tsv")
        };
        let mut db_path = env::var("RENDEZVOUS_DB")
            .map(PathBuf::from)
            .unwrap_or(default_db);
        let mut stats_interval_secs: u64 = 15;
        // Predefinito: modalità LAN. La mappatura si attiva solo con --upnp.
        let mut auto_port_forward = false;
        let mut external_port: Option<u16> = None;
        let mut upnp_lease_secs: u32 = DEFAULT_UPNP_LEASE_SECS;
        let mut gateway: Option<Ipv4Addr> = None;

        let mut args = args.into_iter();
        while let Some(arg) = args.next() {
            match arg.as_str() {
                "--bind" | "-b" => {
                    if let Some(val) = args.next() {
                        bind_ip = val;
                    }
                }
                "--port" | "-p" => {
                    if let Some(val) = args.next() {
                        if let Ok(p) = val.parse::<u16>() {
                            port = p;
                        }
                    }
                }
                "--db" => {
                    if let Some(val) = args.next() {
                        db_path = PathBuf::from(val);
                    }
                }
                "--stats" => {
                    if let Some(val) = args.next() {
                        if let Ok(s) = val.parse::<u64>() {
                            stats_interval_secs = s.max(1);
                        }
                    }
                }
                "--no-upnp" => {
                    auto_port_forward = false;
                }
                "--upnp" => {
                    auto_port_forward = true;
                }
                "--external-port" => {
                    if let Some(val) = args.next() {
                        if let Ok(p) = val.parse::<u16>() {
                            external_port = Some(p);
                        }
                    }
                }
                "--upnp-lease" => {
                    let val = args
                        .next()
                        .ok_or_else(|| "--upnp-lease richiede un valore in secondi".to_string())?;
                    let secs = val
                        .parse::<u32>()
                        .map_err(|_| format!("durata --upnp-lease non valida: {}", val))?;
                    if secs < MIN_UPNP_LEASE_SECS {
                        return Err(format!(
                            "--upnp-lease richiede una durata finita di almeno {} secondi (0 = permanente non è ammesso)",
                            MIN_UPNP_LEASE_SECS
                        ));
                    }
                    upnp_lease_secs = secs;
                }
                "--gateway" => {
                    if let Some(val) = args.next() {
                        if let Ok(ip) = val.parse::<Ipv4Addr>() {
                            gateway = Some(ip);
                        }
                    }
                }
                "--help" | "-h" => {
                    println!("Rendez-Vous Server UDP/KCP v1.1.0");
                    println!("Uso: rendezvous_server.exe [OPZIONI]");
                    println!("  --bind, -b <IP>       Indirizzo di ascolto (default: 0.0.0.0)");
                    println!("  --port, -p <PORTA>    Porta UDP (default: 21116)");
                    println!("  --db <FILE>           Database ID persistenti (default: %ProgramData%\\InfinityRemote\\rendezvous_registry.tsv)");
                    println!("  --stats <SECONDI>     Intervallo log statistiche (default: 15)");
                    println!("  --upnp                Apre la porta sul router per l'accesso da fuori casa (default: modalità LAN, nessuna richiesta al router)");
                    println!("  --no-upnp             Non aprire la porta sul router (modalità LAN, predefinita; serve solo per annullare --upnp)");
                    println!("  --external-port <P>   Porta pubblica sul router (default: uguale a --port)");
                    println!(
                        "  --upnp-lease <SEC>    Durata finita del mapping in secondi, minimo {} (default: {})",
                        MIN_UPNP_LEASE_SECS, DEFAULT_UPNP_LEASE_SECS
                    );
                    println!("  --gateway <IP>        Gateway per NAT-PMP (default: dedotto)");
                    std::process::exit(0);
                }
                _ => {}
            }
        }

        // RENDEZVOUS_NO_UPNP è un blocco esplicito: vince anche su --upnp.
        if env::var("RENDEZVOUS_NO_UPNP").is_ok() {
            auto_port_forward = false;
        }

        Ok(Self {
            bind_ip,
            port,
            db_path,
            stats_interval_secs,
            auto_port_forward,
            external_port: external_port.unwrap_or(port),
            upnp_lease_secs,
            gateway,
        })
    }
}

#[derive(Default)]
struct Telemetry {
    rx_packets: u64,
    tx_packets: u64,
    punch_requests: u64,
    relayed_kcp_packets: u64,
    relayed_kcp_bytes: u64,
    dropped_packets: u64,
    /// Vero quando un client è arrivato dall'IP pubblico (porta aperta).
    wan_seen: bool,
}

fn is_private_ipv4(ip: std::net::IpAddr) -> bool {
    match ip {
        std::net::IpAddr::V4(v4) => v4.is_private() || v4.is_loopback() || v4.is_link_local(),
        std::net::IpAddr::V6(_) => true,
    }
}

fn now_millis() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

/// Identificatore dell'istanza del server, diverso dopo ogni riavvio.
fn server_instance_id() -> u64 {
    static ID: std::sync::OnceLock<u64> = std::sync::OnceLock::new();
    *ID.get_or_init(|| now_millis().wrapping_mul(0x9E37_79B9_7F4A_7C15) | 1)
}

fn send_back(
    socket: &UdpSocket,
    stats: &mut Telemetry,
    tx_buf: &mut Vec<u8>,
    pkt: &Packet<'_>,
    version: u8,
    dst: SocketAddr,
) {
    encode_packet_version(pkt, version, tx_buf);
    if socket.send_to(tx_buf, dst).is_ok() {
        stats.tx_packets += 1;
    }
}

fn handle_datagram(
    buf: &[u8],
    src_addr: SocketAddr,
    socket: &UdpSocket,
    registry: &mut PeerRegistry,
    tx_buf: &mut Vec<u8>,
    stats: &mut Telemetry,
    server_port: u16,
) {
    stats.rx_packets += 1;

    let (pkt, incoming_version) = match parse_packet_versioned(buf) {
        Ok(p) => p,
        Err(_) => {
            stats.dropped_packets += 1;
            return;
        }
    };

    match pkt {
        Packet::RegisterReq {
            token,
            device_type,
            lan_addr,
            pass_hash,
        } => {
            match registry.register_or_refresh(token, device_type, src_addr, lan_addr, pass_hash) {
                Ok((assigned_id, public_addr, is_new, revoked)) => {
                    println!(
                        "[REGISTER] ID={} ({}) | Pub={} | LAN={} | {}",
                        format_device_id(assigned_id),
                        device_type.label(),
                        public_addr,
                        lan_addr,
                        if is_new { "NUOVO ID" } else { "RICONNESSO" }
                    );

                    send_back(
                        socket,
                        stats,
                        tx_buf,
                        &Packet::RegisterAck {
                            assigned_id,
                            public_addr,
                            status: 0,
                            instance_id: server_instance_id(),
                        },
                        incoming_version,
                        src_addr,
                    );
                    // Nuova registrazione con indirizzo o credenziali cambiati:
                    // il server ha revocato le sessioni del dispositivo e lo
                    // comunica a entrambi i lati, anche se in P2P.
                    for notice in revoked {
                        if let Some(sock) = notice.recipient_sock {
                            let other_id = if notice.session.source_id == notice.recipient_id {
                                notice.session.target_id
                            } else {
                                notice.session.source_id
                            };
                            println!(
                                "[REVOKE] Sessione {} revocata per {}; avviso a {}",
                                notice.session.session_id,
                                format_device_id(assigned_id),
                                format_device_id(notice.recipient_id)
                            );
                            send_back(
                                socket,
                                stats,
                                tx_buf,
                                &Packet::DisconnectNotify {
                                    source_id: other_id,
                                    target_id: notice.recipient_id,
                                    session_id: notice.session.session_id,
                                },
                                PROTOCOL_VERSION,
                                sock,
                            );
                        }
                    }
                    // Se arriva un client dall'IP pubblico significa che il port
                    // forwarding sul router funziona: lo segnaliamo una volta.
                    if !stats.wan_seen && !is_private_ipv4(src_addr.ip()) {
                        stats.wan_seen = true;
                        println!(
                            "[WAN] Connessione da Internet riuscita ({}): il port \
                         forwarding è attivo, il PC è raggiungibile da fuori casa.",
                            src_addr
                        );
                    }
                }
                Err(err_status) => {
                    stats.dropped_packets += 1;
                    send_back(
                        socket,
                        stats,
                        tx_buf,
                        &Packet::RegisterAck {
                            assigned_id: 0,
                            public_addr: SocketAddrV4::new(Ipv4Addr::UNSPECIFIED, 0),
                            status: err_status,
                            instance_id: server_instance_id(),
                        },
                        incoming_version,
                        src_addr,
                    );
                }
            }
        }

        Packet::HeartbeatPing {
            device_id,
            timestamp_ms,
        } => {
            if registry.heartbeat(device_id, src_addr) {
                let online_peers = registry.online_count() as u32;
                send_back(
                    socket,
                    stats,
                    tx_buf,
                    &Packet::HeartbeatPong {
                        timestamp_ms,
                        online_peers,
                    },
                    incoming_version,
                    src_addr,
                );
            } else {
                stats.dropped_packets += 1;
            }
        }

        Packet::ConnectReq {
            source_id,
            target_id,
            token,
            pass_hash,
            attempt_id,
        } => {
            if incoming_version == LEGACY_PROTOCOL_VERSION {
                // Client non aggiornato: nessuna sessione creata, risposta esplicita.
                stats.dropped_packets += 1;
                println!(
                    "[UPDATE_REQUIRED] {} -> {} da {}: client con protocollo v0x{:02X} non aggiornato",
                    format_device_id(source_id),
                    format_device_id(target_id),
                    src_addr,
                    incoming_version
                );
                send_back(
                    socket,
                    stats,
                    tx_buf,
                    &Packet::ConnectErr {
                        target_id,
                        err_code: protocol::ConnectErrCode::UpdateRequired,
                        attempt_id,
                    },
                    incoming_version,
                    src_addr,
                );
                return;
            }
            stats.punch_requests += 1;
            match registry
                .initiate_connection(source_id, target_id, token, pass_hash, src_addr, attempt_id)
            {
                Ok(pair) => {
                    println!(
                        "[PUNCH] {} -> {} | ConvID={} | SessionID={} | Pub: {} <-> {} | LAN: {} <-> {}",
                        format_device_id(pair.source_id),
                        format_device_id(pair.target_id),
                        pair.conv_id,
                        pair.session_id,
                        pair.source_public,
                        pair.target_public,
                        pair.source_lan,
                        pair.target_lan
                    );

                    // 1. Invia coordinate del Controller al PC Host (target)
                    encode_packet(
                        &Packet::PunchInit {
                            peer_id: pair.source_id,
                            peer_public: pair.source_public,
                            peer_lan: pair.source_lan,
                            conv_id: pair.conv_id,
                            session_id: pair.session_id,
                            role: PunchRole::Host,
                            attempt_id: pair.attempt_id,
                        },
                        tx_buf,
                    );
                    if socket.send_to(tx_buf, pair.target_sock).is_ok() {
                        stats.tx_packets += 1;
                    }

                    // 2. Invia coordinate del PC Host al Controller (source)
                    encode_packet(
                        &Packet::PunchInit {
                            peer_id: pair.target_id,
                            peer_public: pair.target_public,
                            peer_lan: pair.target_lan,
                            conv_id: pair.conv_id,
                            session_id: pair.session_id,
                            role: PunchRole::Client,
                            attempt_id: pair.attempt_id,
                        },
                        tx_buf,
                    );
                    if socket.send_to(tx_buf, pair.source_sock).is_ok() {
                        stats.tx_packets += 1;
                    }
                }
                Err(err_code) => {
                    println!(
                        "[CONNECT_ERR] {} -> {} | Motivo={:?}",
                        format_device_id(source_id),
                        format_device_id(target_id),
                        err_code
                    );
                    send_back(
                        socket,
                        stats,
                        tx_buf,
                        &Packet::ConnectErr {
                            target_id,
                            err_code,
                            attempt_id,
                        },
                        incoming_version,
                        src_addr,
                    );
                }
            }
        }

        Packet::RelayOpenReq {
            source_id,
            target_id,
            conv_id,
            session_id,
        } => {
            match registry.verify_relay_open(source_id, target_id, conv_id, session_id, src_addr) {
                RelayCheck::Authorized {
                    target_sock,
                    conv_id: conv,
                    session_id: sid,
                } => {
                    println!(
                        "[RELAY_FALLBACK] Attivato ponte UDP/KCP: {} <-> {} (ConvID={} SessionID={})",
                        format_device_id(source_id),
                        format_device_id(target_id),
                        conv,
                        sid
                    );
                    send_back(
                        socket,
                        stats,
                        tx_buf,
                        &Packet::RelayOpenAck {
                            peer_id: target_id,
                            conv_id: conv,
                            session_id: sid,
                            status: 0,
                        },
                        incoming_version,
                        src_addr,
                    );
                    send_back(
                        socket,
                        stats,
                        tx_buf,
                        &Packet::RelayOpenAck {
                            peer_id: source_id,
                            conv_id: conv,
                            session_id: sid,
                            status: 0,
                        },
                        PROTOCOL_VERSION,
                        target_sock,
                    );
                }
                RelayCheck::Rejected => {
                    stats.dropped_packets += 1;
                    println!(
                        "[RELAY_REJECT] {} -> {} (ConvID={} SessionID={}) da {}: sessione non valida o peer non attivo",
                        format_device_id(source_id),
                        format_device_id(target_id),
                        conv_id,
                        session_id,
                        src_addr
                    );
                    send_back(
                        socket,
                        stats,
                        tx_buf,
                        &Packet::RelayOpenAck {
                            peer_id: target_id,
                            conv_id,
                            session_id,
                            status: 1,
                        },
                        incoming_version,
                        src_addr,
                    );
                }
                RelayCheck::AlreadyClosed => {}
            }
        }

        Packet::RelayKcpData {
            source_id,
            target_id,
            session_id,
            kcp_frame,
        } => match registry.verify_relay_data(source_id, target_id, session_id, src_addr) {
            RelayCheck::Authorized { target_sock, .. } => {
                if socket.send_to(buf, target_sock).is_ok() {
                    stats.tx_packets += 1;
                    stats.relayed_kcp_packets += 1;
                    stats.relayed_kcp_bytes += kcp_frame.len() as u64;
                }
            }
            RelayCheck::Rejected => {
                stats.dropped_packets += 1;
            }
            RelayCheck::AlreadyClosed => {}
        },

        Packet::DisconnectNotify {
            source_id,
            target_id,
            session_id,
        } => match registry.close_session(session_id, source_id, target_id, src_addr) {
            CloseOutcome::Closed { target_sock } => {
                println!(
                    "[DISCONNECT] {} X {} (SessionID={})",
                    format_device_id(source_id),
                    format_device_id(target_id),
                    session_id
                );
                if let Some(target_sock) = target_sock {
                    send_back(
                        socket,
                        stats,
                        tx_buf,
                        &Packet::DisconnectNotify {
                            source_id,
                            target_id,
                            session_id,
                        },
                        PROTOCOL_VERSION,
                        target_sock,
                    );
                }
            }
            CloseOutcome::Rejected => {
                stats.dropped_packets += 1;
            }
            CloseOutcome::AlreadyClosed => {
                if let Some(target_sock) =
                    registry.confirm_closed_target(session_id, source_id, target_id, src_addr)
                {
                    send_back(
                        socket,
                        stats,
                        tx_buf,
                        &Packet::DisconnectNotify {
                            source_id,
                            target_id,
                            session_id,
                        },
                        PROTOCOL_VERSION,
                        target_sock,
                    );
                }
            }
        },

        Packet::DiscoverReq => {
            encode_packet(&Packet::DiscoverAck { server_port }, tx_buf);
            if socket.send_to(tx_buf, src_addr).is_ok() {
                stats.tx_packets += 1;
                println!("[DISCOVER] Risposta inviata a {}", src_addr);
            }
        }

        Packet::PresenceReq {
            source_id,
            token,
            ids,
        } => match registry.presence(source_id, token, src_addr, &ids) {
            Some(states) => send_back(
                socket,
                stats,
                tx_buf,
                &Packet::PresenceAck { states },
                incoming_version,
                src_addr,
            ),
            None => stats.dropped_packets += 1,
        },

        _ => {
            stats.dropped_packets += 1;
        }
    }
}

/// Rimozione del mapping UPnP alla chiusura del server (solo Windows).
#[cfg(windows)]
mod wan_cleanup {
    use std::sync::atomic::{AtomicU16, Ordering};

    static MAPPED_EXTERNAL_PORT: AtomicU16 = AtomicU16::new(0);

    unsafe extern "system" fn on_console_event(_ctrl_type: u32) -> i32 {
        let port = MAPPED_EXTERNAL_PORT.swap(0, Ordering::SeqCst);
        if port != 0 {
            use std::io::Write;
            let msg = if crate::upnp::close_udp_port(port) {
                format!("[UPNP] Mapping UDP {} rimosso dal router.", port)
            } else {
                format!(
                    "[UPNP] Rimozione del mapping UDP {} non riuscita: si chiude alla scadenza del lease.",
                    port
                )
            };
            let mut out = std::io::stdout();
            let _ = writeln!(out, "\n{}", msg);
            let _ = out.flush();
        }
        1
    }

    /// Registra la rimozione del mapping UPnP alla chiusura (Ctrl+C, chiusura
    /// finestra, uscita di Windows). Ritorna false se la registrazione fallisce.
    pub fn register(port: u16) -> bool {
        MAPPED_EXTERNAL_PORT.store(port, Ordering::SeqCst);
        let ok = unsafe {
            extern "system" {
                fn SetConsoleCtrlHandler(
                    handler: Option<unsafe extern "system" fn(u32) -> i32>,
                    add: i32,
                ) -> i32;
            }
            SetConsoleCtrlHandler(Some(on_console_event), 1) != 0
        };
        if !ok {
            MAPPED_EXTERNAL_PORT.store(0, Ordering::SeqCst);
        }
        ok
    }
}

fn main() {
    // Il server stampa testo UTF-8 (italiano): senza questo, nella console di
    // Windows le lettere accentate apparirebbero corrotte.
    #[cfg(windows)]
    unsafe {
        extern "system" {
            fn SetConsoleOutputCP(code_page: u32) -> i32;
        }
        SetConsoleOutputCP(65001);
    }

    let cfg = ServerConfig::from_args();
    let bind_addr = format!("{}:{}", cfg.bind_ip, cfg.port);

    // 1. Apre la porta sul router (se richiesto). Va fatto prima di legare il
    //    socket del server perché il test STUN ha bisogno della porta libera.
    let mapping = if cfg.auto_port_forward {
        upnp::open_udp_port(
            cfg.port,
            cfg.external_port,
            cfg.upnp_lease_secs,
            cfg.gateway,
            true,
        )
    } else {
        None
    };

    // Rimuove il mapping UPnP alla chiusura, quando il router lo supporta
    // (DeletePortMapping è disponibile solo via UPnP; NAT-PMP scade col lease).
    #[cfg(windows)]
    let auto_remove = match mapping.as_ref() {
        Some(m) if m.method == "UPnP" => wan_cleanup::register(m.external_port),
        _ => false,
    };
    #[cfg(not(windows))]
    let auto_remove = false;

    // 2. Verifica reale: come ci vede Internet sulla nostra porta?
    //    Solo se il mapping è richiesto: in modalità LAN nessuna richiesta al
    //    router né a Internet.
    let diagnosis = if cfg.auto_port_forward {
        Some(upnp::diagnose(
            cfg.port,
            cfg.external_port,
            mapping.as_ref().and_then(|m| m.external_ip),
        ))
    } else {
        None
    };

    let socket = match UdpSocket::bind(&bind_addr) {
        Ok(s) => s,
        Err(e) if e.kind() == ErrorKind::AddrInUse => {
            // Caso tipico: si lancia il server due volte (o resta aperta la
            // finestra precedente). Non è un guasto: è già attivo.
            eprintln!(
                "Il server è già in esecuzione: la porta UDP {} è occupata.\n\
                 Chiudi la finestra dell'altra istanza, oppure fermala con:\n  \
                 Get-Process rendezvous_server | Stop-Process -Force\n\
                 Poi rilancia questo comando.",
                cfg.port
            );
            std::process::exit(0);
        }
        Err(e) => {
            eprintln!(
                "ERRORE FATALE: impossibile avviare socket UDP su {}: {}",
                bind_addr, e
            );
            std::process::exit(1);
        }
    };

    socket
        .set_read_timeout(Some(Duration::from_millis(100)))
        .expect("Impossibile impostare read timeout UDP");

    let running = Arc::new(AtomicBool::new(true));
    let mut registry = PeerRegistry::new(Some(cfg.db_path.clone()));

    println!("=================================================================");
    println!("  RENDEZ-VOUS SERVER KCP/UDP v2.0.0 - INFINITYREMOTE");
    println!("=================================================================");
    println!("  Ascolto UDP      : {}", bind_addr);
    println!("  Database ID      : {}", cfg.db_path.display());
    println!("  ID salvati       : {}", registry.total_registered_ids());
    println!("  Protocollo       : RV v2 (Hole Punching + KCP Relay VP9/AV1)");
    println!(
        "  Port forwarding  : {}",
        match (&mapping, cfg.auto_port_forward) {
            (Some(m), _) => {
                let removal = if auto_remove {
                    "rimossa alla chiusura del server".to_string()
                } else if m.method == "UPnP" {
                    "rimozione automatica non registrata".to_string()
                } else {
                    format!("si chiude alla scadenza ({} s)", cfg.upnp_lease_secs)
                };
                format!(
                    "{} -> UDP {} aperta sul router, lease {} s ({}) - per non aprirla: avvia senza --upnp",
                    m.method, m.external_port, cfg.upnp_lease_secs, removal
                )
            }
            (None, true) =>
                "automatico non riuscito (router senza UPnP/NAT-PMP) - per la sola LAN: --no-upnp"
                    .to_string(),
            (None, false) =>
                "disattivato (modalità LAN predefinita) - per l'accesso da fuori casa: --upnp"
                    .to_string(),
        }
    );
    println!("-----------------------------------------------------------------");
    match diagnosis.as_ref() {
        Some(d) => {
            println!("  Raggiungibilità da Internet");
            print!("{}", d.report(cfg.port));
        }
        None => {
            println!("  Raggiungibilità da Internet: non verificata (modalità LAN)");
            println!("  Per l'accesso da fuori casa: riavvia con --upnp");
        }
    }
    println!("=================================================================");
    println!("Server attivo. Premi Ctrl+C per arrestare.\n");

    // 3. Rinnova periodicamente il mapping: alcuni router assegnano lease brevi
    //    e senza rinnovo la porta si chiuderebbe da sola.
    if cfg.auto_port_forward {
        upnp::spawn_keeper(
            cfg.port,
            cfg.external_port,
            cfg.upnp_lease_secs,
            cfg.gateway,
            false,
            diagnosis.as_ref().is_some_and(|d| d.reachable),
        );
    }

    let mut rx_buf = [0u8; MAX_PACKET_SIZE];
    let mut tx_buf = Vec::with_capacity(256);
    let mut stats = Telemetry::default();
    let mut last_housekeeping = Instant::now();
    let mut last_stats = Instant::now();

    while running.load(Ordering::Relaxed) {
        match socket.recv_from(&mut rx_buf) {
            Ok((len, src_addr)) => {
                // Un pacchetto malformato non deve mai poter terminare il
                // processo: un panic qui ucciderebbe il server (e quindi
                // impedirebbe a tutti i client di registrarsi).
                let handled = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                    handle_datagram(
                        &rx_buf[..len],
                        src_addr,
                        &socket,
                        &mut registry,
                        &mut tx_buf,
                        &mut stats,
                        cfg.port,
                    );
                }));
                if handled.is_err() {
                    stats.dropped_packets += 1;
                    eprintln!("[WARN] Pacchetto da {} scartato (errore interno)", src_addr);
                }
            }
            Err(ref e) if e.kind() == ErrorKind::WouldBlock || e.kind() == ErrorKind::TimedOut => {}
            Err(ref e) if e.kind() == ErrorKind::ConnectionReset => {
                // Windows UDP ICMP Port Unreachable (WSAECONNRESET): ignora in sicurezza
            }
            Err(e) => {
                eprintln!("[WARN] Errore ricezione UDP: {}", e);
            }
        }

        if last_housekeeping.elapsed() >= Duration::from_secs(5) {
            let expired = registry.evict_expired();
            for id in expired {
                println!(
                    "[TIMEOUT] Dispositivo offline rimosso: {}",
                    format_device_id(id)
                );
            }
            last_housekeeping = Instant::now();
        }

        if last_stats.elapsed() >= Duration::from_secs(cfg.stats_interval_secs) {
            let relayed_mb = (stats.relayed_kcp_bytes as f64) / (1024.0 * 1024.0);
            let (hosts, mobiles, ctrls) = registry.online_breakdown();
            println!(
                "[STATS t={}ms] Online={} (Host={} Mobile={} Ctrl={}) | Salvati={} | RX={} TX={} | Punch={} | RelayKCP={} pkt ({:.2} MB) | Drop={}",
                now_millis(),
                registry.online_count(),
                hosts,
                mobiles,
                ctrls,
                registry.total_registered_ids(),
                stats.rx_packets,
                stats.tx_packets,
                stats.punch_requests,
                stats.relayed_kcp_packets,
                relayed_mb,
                stats.dropped_packets
            );
            last_stats = Instant::now();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::protocol::{parse_packet, ConnectErrCode, DeviceType};

    #[test]
    fn test_conv_id_never_collides_with_magic() {
        let mut reg = PeerRegistry::new(None);
        for _ in 0..10_000 {
            let conv = reg.next_conv_id();
            assert_ne!(conv, 0);
            assert_ne!(&conv.to_le_bytes()[0..2], b"RV");
            assert_ne!(&conv.to_be_bytes()[0..2], b"RV");
        }
    }

    #[test]
    fn test_zero_token_rejected() {
        let mut reg = PeerRegistry::new(None);
        let res = reg.register_or_refresh(
            [0u8; 16],
            DeviceType::PcHost,
            "127.0.0.1:40000".parse().unwrap(),
            SocketAddrV4::new(Ipv4Addr::new(192, 168, 1, 2), 40000),
            [0u8; 32],
        );
        assert_eq!(res, Err(1));
    }

    #[test]
    fn test_lan_discovery() {
        let server_sock = UdpSocket::bind("127.0.0.1:0").unwrap();
        let server_addr = server_sock.local_addr().unwrap();
        let client = UdpSocket::bind("127.0.0.1:0").unwrap();
        client
            .set_read_timeout(Some(Duration::from_secs(2)))
            .unwrap();

        let mut registry = PeerRegistry::new(None);
        let mut rx_buf = [0u8; MAX_PACKET_SIZE];
        let mut tx_buf = Vec::new();
        let mut stats = Telemetry::default();
        let mut pkt = Vec::new();

        encode_packet(&Packet::DiscoverReq, &mut pkt);
        client.send_to(&pkt, server_addr).unwrap();

        let (len, src) = server_sock.recv_from(&mut rx_buf).unwrap();
        handle_datagram(
            &rx_buf[..len],
            src,
            &server_sock,
            &mut registry,
            &mut tx_buf,
            &mut stats,
            21116,
        );

        let (len, _) = client.recv_from(&mut rx_buf).unwrap();
        assert_eq!(
            parse_packet(&rx_buf[..len]).unwrap(),
            Packet::DiscoverAck { server_port: 21116 }
        );
    }

    #[test]
    fn test_full_rendezvous_punch_relay_and_disconnect() {
        let server_sock = UdpSocket::bind("127.0.0.1:0").unwrap();
        let server_addr = server_sock.local_addr().unwrap();

        let pc_host = UdpSocket::bind("127.0.0.1:0").unwrap();
        pc_host
            .set_read_timeout(Some(Duration::from_secs(2)))
            .unwrap();

        let phone_ctrl = UdpSocket::bind("127.0.0.1:0").unwrap();
        phone_ctrl
            .set_read_timeout(Some(Duration::from_secs(2)))
            .unwrap();

        let mut registry = PeerRegistry::new(None);
        let mut rx_srv = [0u8; MAX_PACKET_SIZE];
        let mut tx_srv = Vec::new();
        let mut stats = Telemetry::default();

        let host_token = [0xAAu8; 16];
        let host_pass = [0x11u8; 32];
        let mut pkt_buf = Vec::new();
        encode_packet(
            &Packet::RegisterReq {
                token: host_token,
                device_type: DeviceType::PcHost,
                lan_addr: SocketAddrV4::new(Ipv4Addr::new(192, 168, 1, 50), 45000),
                pass_hash: host_pass,
            },
            &mut pkt_buf,
        );
        pc_host.send_to(&pkt_buf, server_addr).unwrap();

        let (len, src) = server_sock.recv_from(&mut rx_srv).unwrap();
        handle_datagram(
            &rx_srv[..len],
            src,
            &server_sock,
            &mut registry,
            &mut tx_srv,
            &mut stats,
            21116,
        );

        let mut rx_cli = [0u8; MAX_PACKET_SIZE];
        let (len, _) = pc_host.recv_from(&mut rx_cli).unwrap();
        let host_id = match parse_packet(&rx_cli[..len]).unwrap() {
            Packet::RegisterAck {
                assigned_id,
                status,
                ..
            } => {
                assert_eq!(status, 0);
                assert!((100_000_000..=999_999_999).contains(&assigned_id));
                assigned_id
            }
            other => panic!("Atteso RegisterAck, ricevuto {:?}", other),
        };

        let phone_token = [0xBBu8; 16];
        encode_packet(
            &Packet::RegisterReq {
                token: phone_token,
                device_type: DeviceType::MobileController,
                lan_addr: SocketAddrV4::new(Ipv4Addr::new(192, 168, 1, 88), 51000),
                pass_hash: [0u8; 32],
            },
            &mut pkt_buf,
        );
        phone_ctrl.send_to(&pkt_buf, server_addr).unwrap();

        let (len, src) = server_sock.recv_from(&mut rx_srv).unwrap();
        handle_datagram(
            &rx_srv[..len],
            src,
            &server_sock,
            &mut registry,
            &mut tx_srv,
            &mut stats,
            21116,
        );

        let (len, _) = phone_ctrl.recv_from(&mut rx_cli).unwrap();
        let phone_id = match parse_packet(&rx_cli[..len]).unwrap() {
            Packet::RegisterAck { assigned_id, .. } => assigned_id,
            other => panic!("Atteso RegisterAck, ricevuto {:?}", other),
        };
        assert_ne!(host_id, phone_id);
        assert_eq!(registry.online_breakdown(), (1, 1, 0));

        // Password errata -> ConnectErr::InvalidPassword
        encode_packet(
            &Packet::ConnectReq {
                source_id: phone_id,
                target_id: host_id,
                token: phone_token,
                pass_hash: [0x99u8; 32],
                attempt_id: 0,
            },
            &mut pkt_buf,
        );
        phone_ctrl.send_to(&pkt_buf, server_addr).unwrap();
        let (len, src) = server_sock.recv_from(&mut rx_srv).unwrap();
        handle_datagram(
            &rx_srv[..len],
            src,
            &server_sock,
            &mut registry,
            &mut tx_srv,
            &mut stats,
            21116,
        );
        let (len, _) = phone_ctrl.recv_from(&mut rx_cli).unwrap();
        assert_eq!(
            parse_packet(&rx_cli[..len]).unwrap(),
            Packet::ConnectErr {
                target_id: host_id,
                err_code: ConnectErrCode::InvalidPassword,
                attempt_id: 0,
            }
        );

        // Connessione valida -> PunchInit ad entrambi i peer
        encode_packet(
            &Packet::ConnectReq {
                source_id: phone_id,
                target_id: host_id,
                token: phone_token,
                pass_hash: host_pass,
                attempt_id: 0,
            },
            &mut pkt_buf,
        );
        phone_ctrl.send_to(&pkt_buf, server_addr).unwrap();
        let (len, src) = server_sock.recv_from(&mut rx_srv).unwrap();
        handle_datagram(
            &rx_srv[..len],
            src,
            &server_sock,
            &mut registry,
            &mut tx_srv,
            &mut stats,
            21116,
        );

        let mut rx_host = [0u8; MAX_PACKET_SIZE];
        let mut rx_phone = [0u8; MAX_PACKET_SIZE];
        let (len_h, _) = pc_host.recv_from(&mut rx_host).unwrap();
        let host_punch = parse_packet(&rx_host[..len_h]).unwrap();
        let (len_p, _) = phone_ctrl.recv_from(&mut rx_phone).unwrap();
        let phone_punch = parse_packet(&rx_phone[..len_p]).unwrap();

        let (conv_h, conv_p, sess_h, sess_p) = match (host_punch, phone_punch) {
            (
                Packet::PunchInit {
                    peer_id: p1,
                    conv_id: c1,
                    session_id: s1,
                    role: r1,
                    ..
                },
                Packet::PunchInit {
                    peer_id: p2,
                    conv_id: c2,
                    session_id: s2,
                    role: r2,
                    ..
                },
            ) => {
                assert_eq!(p1, phone_id);
                assert_eq!(p2, host_id);
                assert_eq!(r1, PunchRole::Host);
                assert_eq!(r2, PunchRole::Client);
                (c1, c2, s1, s2)
            }
            other => panic!("PunchInit non validi: {:?}", other),
        };
        let conv_id = conv_h;
        assert_eq!(conv_h, conv_p);
        assert_eq!(sess_h, sess_p);
        assert_ne!(sess_h, 0);
        let session_id = sess_h;

        // Un socket che non deve ricevere nulla (timeout breve, poi ripristinato).
        let expect_nothing = |sock: &UdpSocket| {
            sock.set_read_timeout(Some(Duration::from_millis(150)))
                .unwrap();
            let mut tmp = [0u8; 64];
            assert!(sock.recv_from(&mut tmp).is_err(), "pacchetto inatteso");
            sock.set_read_timeout(Some(Duration::from_secs(2))).unwrap();
        };

        // RelayOpenReq valido -> RelayOpenAck status 0 a entrambi i peer
        encode_packet(
            &Packet::RelayOpenReq {
                source_id: phone_id,
                target_id: host_id,
                conv_id,
                session_id,
            },
            &mut pkt_buf,
        );
        phone_ctrl.send_to(&pkt_buf, server_addr).unwrap();
        let (len, src) = server_sock.recv_from(&mut rx_srv).unwrap();
        handle_datagram(
            &rx_srv[..len],
            src,
            &server_sock,
            &mut registry,
            &mut tx_srv,
            &mut stats,
            21116,
        );
        let (len_r, _) = phone_ctrl.recv_from(&mut rx_phone).unwrap();
        assert_eq!(
            parse_packet(&rx_phone[..len_r]).unwrap(),
            Packet::RelayOpenAck {
                peer_id: host_id,
                conv_id,
                session_id,
                status: 0,
            }
        );
        let (len_r, _) = pc_host.recv_from(&mut rx_host).unwrap();
        assert_eq!(
            parse_packet(&rx_host[..len_r]).unwrap(),
            Packet::RelayOpenAck {
                peer_id: phone_id,
                conv_id,
                session_id,
                status: 0,
            }
        );

        // Relay frame KCP simulato (VP9/AV1) dal PC Host al Telefono
        let fake_kcp_vp9_chunk = b"KCP_HEADER_VP9_KEYFRAME_PAYLOAD_12345";
        encode_packet(
            &Packet::RelayKcpData {
                source_id: host_id,
                target_id: phone_id,
                session_id,
                kcp_frame: fake_kcp_vp9_chunk,
            },
            &mut pkt_buf,
        );
        pc_host.send_to(&pkt_buf, server_addr).unwrap();
        let (len, src) = server_sock.recv_from(&mut rx_srv).unwrap();
        handle_datagram(
            &rx_srv[..len],
            src,
            &server_sock,
            &mut registry,
            &mut tx_srv,
            &mut stats,
            21116,
        );

        let (len_r, _) = phone_ctrl.recv_from(&mut rx_cli).unwrap();
        match parse_packet(&rx_cli[..len_r]).unwrap() {
            Packet::RelayKcpData {
                source_id,
                target_id,
                session_id: sid,
                kcp_frame,
            } => {
                assert_eq!(source_id, host_id);
                assert_eq!(target_id, phone_id);
                assert_eq!(sid, session_id);
                assert_eq!(kcp_frame, fake_kcp_vp9_chunk);
            }
            other => panic!("Atteso RelayKcpData, ricevuto {:?}", other),
        }

        // Disconnessione -> inoltra DisconnectNotify e revoca la sessione
        encode_packet(
            &Packet::DisconnectNotify {
                source_id: phone_id,
                target_id: host_id,
                session_id,
            },
            &mut pkt_buf,
        );
        phone_ctrl.send_to(&pkt_buf, server_addr).unwrap();
        let (len, src) = server_sock.recv_from(&mut rx_srv).unwrap();
        handle_datagram(
            &rx_srv[..len],
            src,
            &server_sock,
            &mut registry,
            &mut tx_srv,
            &mut stats,
            21116,
        );

        let (len_d, _) = pc_host.recv_from(&mut rx_host).unwrap();
        assert_eq!(
            parse_packet(&rx_host[..len_d]).unwrap(),
            Packet::DisconnectNotify {
                source_id: phone_id,
                target_id: host_id,
                session_id,
            }
        );

        // Dati della vecchia sessione dopo la chiusura:
        // nessun inoltro, scartati e contabilizzati una sola volta;
        // contatori di pacchetti e byte inoltrati invariati.
        let tx_before = stats.tx_packets;
        let drops_before = stats.dropped_packets;
        let relayed_pkts_before = stats.relayed_kcp_packets;
        let relayed_bytes_before = stats.relayed_kcp_bytes;
        encode_packet(
            &Packet::RelayKcpData {
                source_id: host_id,
                target_id: phone_id,
                session_id,
                kcp_frame: fake_kcp_vp9_chunk,
            },
            &mut pkt_buf,
        );
        pc_host.send_to(&pkt_buf, server_addr).unwrap();
        let (len, src) = server_sock.recv_from(&mut rx_srv).unwrap();
        handle_datagram(
            &rx_srv[..len],
            src,
            &server_sock,
            &mut registry,
            &mut tx_srv,
            &mut stats,
            21116,
        );
        expect_nothing(&phone_ctrl);
        assert_eq!(stats.dropped_packets, drops_before + 1);
        assert_eq!(stats.tx_packets, tx_before);
        assert_eq!(stats.relayed_kcp_packets, relayed_pkts_before);
        assert_eq!(stats.relayed_kcp_bytes, relayed_bytes_before);
        let drops_after_stale = stats.dropped_packets;

        // Disconnessione duplicata: il server conferma di nuovo la revoca
        // al peer senza ripristinare la sessione e senza droppare.
        encode_packet(
            &Packet::DisconnectNotify {
                source_id: phone_id,
                target_id: host_id,
                session_id,
            },
            &mut pkt_buf,
        );
        phone_ctrl.send_to(&pkt_buf, server_addr).unwrap();
        let (len, src) = server_sock.recv_from(&mut rx_srv).unwrap();
        handle_datagram(
            &rx_srv[..len],
            src,
            &server_sock,
            &mut registry,
            &mut tx_srv,
            &mut stats,
            21116,
        );
        let (len_d2, _) = pc_host.recv_from(&mut rx_host).unwrap();
        assert_eq!(
            parse_packet(&rx_host[..len_d2]).unwrap(),
            Packet::DisconnectNotify {
                source_id: phone_id,
                target_id: host_id,
                session_id,
            }
        );
        assert_eq!(stats.dropped_packets, drops_after_stale);
        assert_eq!(stats.tx_packets, tx_before + 1);

        // Nuova connessione tra gli stessi peer -> nuova sessione
        encode_packet(
            &Packet::ConnectReq {
                source_id: phone_id,
                target_id: host_id,
                token: phone_token,
                pass_hash: host_pass,
                attempt_id: 0,
            },
            &mut pkt_buf,
        );
        phone_ctrl.send_to(&pkt_buf, server_addr).unwrap();
        let (len, src) = server_sock.recv_from(&mut rx_srv).unwrap();
        handle_datagram(
            &rx_srv[..len],
            src,
            &server_sock,
            &mut registry,
            &mut tx_srv,
            &mut stats,
            21116,
        );
        let (len_h, _) = pc_host.recv_from(&mut rx_host).unwrap();
        let (len_p, _) = phone_ctrl.recv_from(&mut rx_phone).unwrap();
        let new_session = match (
            parse_packet(&rx_host[..len_h]).unwrap(),
            parse_packet(&rx_phone[..len_p]).unwrap(),
        ) {
            (
                Packet::PunchInit { session_id: s1, .. },
                Packet::PunchInit { session_id: s2, .. },
            ) => {
                assert_eq!(s1, s2);
                assert_ne!(s1, 0);
                assert_ne!(s1, session_id);
                s1
            }
            other => panic!("PunchInit non validi: {:?}", other),
        };

        // Vecchia sessione chiusa (tombstone): dati e apertura relay scartati e contati.
        let drops_before = stats.dropped_packets;
        encode_packet(
            &Packet::RelayKcpData {
                source_id: host_id,
                target_id: phone_id,
                session_id,
                kcp_frame: fake_kcp_vp9_chunk,
            },
            &mut pkt_buf,
        );
        pc_host.send_to(&pkt_buf, server_addr).unwrap();
        let (len, src) = server_sock.recv_from(&mut rx_srv).unwrap();
        handle_datagram(
            &rx_srv[..len],
            src,
            &server_sock,
            &mut registry,
            &mut tx_srv,
            &mut stats,
            21116,
        );
        expect_nothing(&phone_ctrl);
        assert_eq!(stats.dropped_packets, drops_before + 1);

        encode_packet(
            &Packet::RelayOpenReq {
                source_id: phone_id,
                target_id: host_id,
                conv_id,
                session_id,
            },
            &mut pkt_buf,
        );
        phone_ctrl.send_to(&pkt_buf, server_addr).unwrap();
        let (len, src) = server_sock.recv_from(&mut rx_srv).unwrap();
        handle_datagram(
            &rx_srv[..len],
            src,
            &server_sock,
            &mut registry,
            &mut tx_srv,
            &mut stats,
            21116,
        );
        let (len_r, _) = phone_ctrl.recv_from(&mut rx_phone).unwrap();
        assert_eq!(
            parse_packet(&rx_phone[..len_r]).unwrap(),
            Packet::RelayOpenAck {
                peer_id: host_id,
                conv_id,
                session_id,
                status: 1,
            }
        );
        expect_nothing(&pc_host);
        assert_eq!(stats.dropped_packets, drops_before + 2);

        // La nuova sessione funziona.
        encode_packet(
            &Packet::RelayKcpData {
                source_id: host_id,
                target_id: phone_id,
                session_id: new_session,
                kcp_frame: fake_kcp_vp9_chunk,
            },
            &mut pkt_buf,
        );
        pc_host.send_to(&pkt_buf, server_addr).unwrap();
        let (len, src) = server_sock.recv_from(&mut rx_srv).unwrap();
        handle_datagram(
            &rx_srv[..len],
            src,
            &server_sock,
            &mut registry,
            &mut tx_srv,
            &mut stats,
            21116,
        );
        let (len_r, _) = phone_ctrl.recv_from(&mut rx_cli).unwrap();
        match parse_packet(&rx_cli[..len_r]).unwrap() {
            Packet::RelayKcpData {
                source_id,
                target_id,
                session_id: sid,
                kcp_frame,
            } => {
                assert_eq!(source_id, host_id);
                assert_eq!(target_id, phone_id);
                assert_eq!(sid, new_session);
                assert_eq!(kcp_frame, fake_kcp_vp9_chunk);
            }
            other => panic!("Atteso RelayKcpData, ricevuto {:?}", other),
        }
    }

    #[test]
    fn test_legacy_connect_requires_update() {
        let server_sock = UdpSocket::bind("127.0.0.1:0").unwrap();
        let server_addr = server_sock.local_addr().unwrap();
        let host = UdpSocket::bind("127.0.0.1:0").unwrap();
        host.set_read_timeout(Some(Duration::from_secs(2))).unwrap();
        let phone = UdpSocket::bind("127.0.0.1:0").unwrap();
        phone
            .set_read_timeout(Some(Duration::from_secs(2)))
            .unwrap();

        let mut registry = PeerRegistry::new(None);
        let mut rx_srv = [0u8; MAX_PACKET_SIZE];
        let mut pgkt = Vec::new();
        let mut stats = Telemetry::default();
        let mut rx = [0u8; MAX_PACKET_SIZE];

        let host_token = [0xAAu8; 16];
        let host_pass = [0x11u8; 32];
        encode_packet(
            &Packet::RegisterReq {
                token: host_token,
                device_type: DeviceType::PcHost,
                lan_addr: SocketAddrV4::new(Ipv4Addr::new(192, 168, 1, 50), 45000),
                pass_hash: host_pass,
            },
            &mut pgkt,
        );
        host.send_to(&pgkt, server_addr).unwrap();
        let (len, src) = server_sock.recv_from(&mut rx_srv).unwrap();
        handle_datagram(
            &rx_srv[..len],
            src,
            &server_sock,
            &mut registry,
            &mut pgkt,
            &mut stats,
            21116,
        );
        let (len, _) = host.recv_from(&mut rx).unwrap();
        let host_id = match parse_packet(&rx[..len]).unwrap() {
            Packet::RegisterAck { assigned_id, .. } => assigned_id,
            other => panic!("Atteso RegisterAck, ricevuto {:?}", other),
        };

        let phone_token = [0xBBu8; 16];
        encode_packet(
            &Packet::RegisterReq {
                token: phone_token,
                device_type: DeviceType::MobileController,
                lan_addr: SocketAddrV4::new(Ipv4Addr::new(192, 168, 1, 88), 51000),
                pass_hash: [0u8; 32],
            },
            &mut pgkt,
        );
        phone.send_to(&pgkt, server_addr).unwrap();
        let (len, src) = server_sock.recv_from(&mut rx_srv).unwrap();
        handle_datagram(
            &rx_srv[..len],
            src,
            &server_sock,
            &mut registry,
            &mut pgkt,
            &mut stats,
            21116,
        );
        let (len, _) = phone.recv_from(&mut rx).unwrap();
        let phone_id = match parse_packet(&rx[..len]).unwrap() {
            Packet::RegisterAck { assigned_id, .. } => assigned_id,
            other => panic!("Atteso RegisterAck, ricevuto {:?}", other),
        };

        // ConnectReq v0x01: nessuna sessione creata, risposta UpdateRequired v0x01.
        encode_packet_version(
            &Packet::ConnectReq {
                source_id: phone_id,
                target_id: host_id,
                token: phone_token,
                pass_hash: host_pass,
                attempt_id: 0,
            },
            LEGACY_PROTOCOL_VERSION,
            &mut pgkt,
        );
        phone.send_to(&pgkt, server_addr).unwrap();
        let (len, src) = server_sock.recv_from(&mut rx_srv).unwrap();
        handle_datagram(
            &rx_srv[..len],
            src,
            &server_sock,
            &mut registry,
            &mut pgkt,
            &mut stats,
            21116,
        );
        let (len, _) = phone.recv_from(&mut rx).unwrap();
        let (resp, ver) = parse_packet_versioned(&rx[..len]).unwrap();
        assert_eq!(ver, LEGACY_PROTOCOL_VERSION);
        assert_eq!(
            resp,
            Packet::ConnectErr {
                target_id: host_id,
                err_code: ConnectErrCode::UpdateRequired,
                attempt_id: 0,
            }
        );
        assert_eq!(stats.punch_requests, 0);
        assert_eq!(stats.dropped_packets, 1);

        // Il PC Host non riceve nulla.
        host.set_read_timeout(Some(Duration::from_millis(150)))
            .unwrap();
        let mut tmp = [0u8; 64];
        assert!(host.recv_from(&mut tmp).is_err(), "PunchInit inatteso");
    }

    static ENV_LOCK: std::sync::Mutex<()> = std::sync::Mutex::new(());

    fn cfg_args(items: &[&str]) -> Vec<String> {
        items.iter().map(|s| s.to_string()).collect()
    }

    #[test]
    fn test_config_default_is_lan_mode() {
        let _guard = ENV_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        env::remove_var("RENDEZVOUS_NO_UPNP");
        let cfg = ServerConfig::from_args_with(Vec::new()).unwrap();
        assert!(!cfg.auto_port_forward, "il default deve essere LAN");
        assert_eq!(cfg.upnp_lease_secs, 3600, "lease predefinito 1 ora");
    }

    #[test]
    fn test_config_upnp_flag_and_lease_limits() {
        let _guard = ENV_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        env::remove_var("RENDEZVOUS_NO_UPNP");

        let cfg = ServerConfig::from_args_with(cfg_args(&["--upnp"])).unwrap();
        assert!(cfg.auto_port_forward, "--upnp deve attivare il mapping");
        assert_eq!(cfg.upnp_lease_secs, 3600);

        let cfg =
            ServerConfig::from_args_with(cfg_args(&["--upnp", "--upnp-lease", "60"])).unwrap();
        assert_eq!(cfg.upnp_lease_secs, 60, "60 s è il minimo accettato");

        for bad in [
            cfg_args(&["--upnp", "--upnp-lease", "0"]),
            cfg_args(&["--upnp", "--upnp-lease", "59"]),
            cfg_args(&["--upnp", "--upnp-lease", "permanente"]),
            cfg_args(&["--upnp-lease"]),
        ] {
            let err = ServerConfig::from_args_with(bad.clone()).err();
            assert!(err.is_some(), "atteso errore per {:?}", bad);
        }

        let cfg = ServerConfig::from_args_with(cfg_args(&["--upnp", "--no-upnp"])).unwrap();
        assert!(!cfg.auto_port_forward, "--no-upnp annulla --upnp");
    }

    #[test]
    fn test_config_env_blocks_upnp() {
        let _guard = ENV_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        env::set_var("RENDEZVOUS_NO_UPNP", "1");
        let cfg = ServerConfig::from_args_with(cfg_args(&["--upnp"])).unwrap();
        env::remove_var("RENDEZVOUS_NO_UPNP");
        assert!(
            !cfg.auto_port_forward,
            "RENDEZVOUS_NO_UPNP blocca anche --upnp"
        );
    }
}
