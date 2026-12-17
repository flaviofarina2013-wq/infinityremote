use crate::protocol::{ConnectErrCode, DeviceType};
use std::collections::hash_map::RandomState;
use std::collections::{HashMap, HashSet};
use std::fs;
use std::hash::{BuildHasher, Hasher};
use std::io::Write;
use std::net::{Ipv4Addr, SocketAddr, SocketAddrV4};
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

pub const MIN_DEVICE_ID: u32 = 100_000_000;
pub const MAX_DEVICE_ID: u32 = 999_999_999;
pub const ID_SPAN: u32 = MAX_DEVICE_ID - MIN_DEVICE_ID + 1;
pub const PEER_TIMEOUT: Duration = Duration::from_secs(60);

#[derive(Debug, Clone)]
pub struct PeerSession {
    pub device_id: u32,
    pub token: [u8; 16],
    pub device_type: DeviceType,
    pub public_addr: SocketAddr,
    pub public_v4: SocketAddrV4,
    pub lan_addr: SocketAddrV4,
    pub pass_hash: [u8; 32],
    pub last_seen: Instant,
    pub authorized_peers: HashSet<u32>,
}

pub struct PunchPair {
    pub source_id: u32,
    pub source_public: SocketAddrV4,
    pub source_lan: SocketAddrV4,
    pub source_sock: SocketAddr,
    pub target_id: u32,
    pub target_public: SocketAddrV4,
    pub target_lan: SocketAddrV4,
    pub target_sock: SocketAddr,
    pub conv_id: u32,
}

pub struct PeerRegistry {
    token_to_id: HashMap<[u8; 16], u32>,
    id_to_token: HashMap<u32, [u8; 16]>,
    online_peers: HashMap<u32, PeerSession>,
    db_path: Option<PathBuf>,
    entropy_state: RandomState,
    counter: u64,
}

impl PeerRegistry {
    pub fn new(db_path: Option<PathBuf>) -> Self {
        if let Some(path) = db_path.as_ref() {
            if let Some(parent) = path.parent() {
                if !parent.as_os_str().is_empty() {
                    let _ = fs::create_dir_all(parent);
                }
            }
        }
        let mut reg = Self {
            token_to_id: HashMap::new(),
            id_to_token: HashMap::new(),
            online_peers: HashMap::new(),
            db_path,
            entropy_state: RandomState::new(),
            counter: 1,
        };
        reg.load_from_disk();
        reg
    }

    fn next_random_u64(&mut self) -> u64 {
        self.counter = self.counter.wrapping_add(1);
        let mut hasher = self.entropy_state.build_hasher();
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_nanos() as u64)
            .unwrap_or(0);
        hasher.write_u64(nanos);
        hasher.write_u64(self.counter);
        hasher.finish()
    }

    /// ID stabile derivato dal token del dispositivo (come l'ID di RustDesk
    /// deriva dalla chiave della macchina): lo stesso dispositivo ha sempre lo
    /// stesso ID, anche se il database del server viene perso o ricreato.
    /// Un'eventuale collisione (rarissima, 1 su 900 milioni) viene risolta
    /// scorrendo all'ID libero successivo.
    fn allocate_id_for_token(&mut self, token: [u8; 16]) -> u32 {
        if let Some(&existing) = self.token_to_id.get(&token) {
            return existing;
        }
        let mut candidate = derive_device_id(&token);
        loop {
            match self.id_to_token.get(&candidate) {
                Some(&other) if other == token => return candidate,
                None => {
                    self.token_to_id.insert(token, candidate);
                    self.id_to_token.insert(candidate, token);
                    return candidate;
                }
                _ => {
                    candidate = MIN_DEVICE_ID + ((candidate - MIN_DEVICE_ID + 1) % ID_SPAN);
                }
            }
        }
    }

    /// Genera un conv_id KCP che non inizia mai con [0x52, 0x56] ("RV")
    /// né in Little-Endian (ikcp standard) né in Big-Endian.
    pub fn next_conv_id(&mut self) -> u32 {
        loop {
            let raw = (self.next_random_u64() as u32) & 0x7FFF_FFFF;
            let le = raw.to_le_bytes();
            let be = raw.to_be_bytes();
            if raw != 0 && le[0..2] != [0x52, 0x56] && be[0..2] != [0x52, 0x56] {
                return raw;
            }
        }
    }

    pub fn register_or_refresh(
        &mut self,
        token: [u8; 16],
        device_type: DeviceType,
        src_addr: SocketAddr,
        lan_addr: SocketAddrV4,
        pass_hash: [u8; 32],
    ) -> Result<(u32, SocketAddrV4, bool), u8> {
        let public_v4 = to_socket_v4(src_addr);
        if token.iter().all(|&b| b == 0) {
            return Err(1);
        }

        let newly_allocated = !self.token_to_id.contains_key(&token);
        let device_id = self.allocate_id_for_token(token);
        if newly_allocated {
            self.save_to_disk();
        }

        let authorized_peers = self
            .online_peers
            .get(&device_id)
            .map(|p| p.authorized_peers.clone())
            .unwrap_or_default();

        let session = PeerSession {
            device_id,
            token,
            device_type,
            public_addr: src_addr,
            public_v4,
            lan_addr,
            pass_hash,
            last_seen: Instant::now(),
            authorized_peers,
        };

        self.online_peers.insert(device_id, session);
        Ok((device_id, public_v4, newly_allocated))
    }

    pub fn heartbeat(&mut self, device_id: u32, src_addr: SocketAddr) -> bool {
        if let Some(peer) = self.online_peers.get_mut(&device_id) {
            peer.last_seen = Instant::now();
            peer.public_addr = src_addr;
            peer.public_v4 = to_socket_v4(src_addr);
            true
        } else {
            false
        }
    }

    pub fn initiate_connection(
        &mut self,
        source_id: u32,
        target_id: u32,
        source_token: [u8; 16],
        pass_hash: [u8; 32],
        src_addr: SocketAddr,
    ) -> Result<PunchPair, ConnectErrCode> {
        if source_id == target_id {
            return Err(ConnectErrCode::SelfConnect);
        }

        let (source_public, source_lan) = {
            let src = self
                .online_peers
                .get_mut(&source_id)
                .ok_or(ConnectErrCode::UnauthorizedSource)?;
            if src.token != source_token {
                return Err(ConnectErrCode::UnauthorizedSource);
            }
            src.last_seen = Instant::now();
            src.public_addr = src_addr;
            src.public_v4 = to_socket_v4(src_addr);
            (src.public_v4, src.lan_addr)
        };

        let (target_public, target_lan, target_sock) = {
            let tgt = self
                .online_peers
                .get(&target_id)
                .ok_or(ConnectErrCode::PeerOffline)?;
            if tgt.last_seen.elapsed() > PEER_TIMEOUT {
                return Err(ConnectErrCode::PeerOffline);
            }
            let requires_pass = tgt.pass_hash.iter().any(|&b| b != 0);
            if requires_pass && !constant_time_eq(&tgt.pass_hash, &pass_hash) {
                return Err(ConnectErrCode::InvalidPassword);
            }
            (tgt.public_v4, tgt.lan_addr, tgt.public_addr)
        };

        if let Some(src) = self.online_peers.get_mut(&source_id) {
            src.authorized_peers.insert(target_id);
        }
        if let Some(tgt) = self.online_peers.get_mut(&target_id) {
            tgt.authorized_peers.insert(source_id);
        }

        let conv_id = self.next_conv_id();
        Ok(PunchPair {
            source_id,
            source_public,
            source_lan,
            source_sock: src_addr,
            target_id,
            target_public,
            target_lan,
            target_sock,
            conv_id,
        })
    }

    pub fn authorize_relay(
        &mut self,
        source_id: u32,
        target_id: u32,
        src_addr: SocketAddr,
    ) -> Option<SocketAddr> {
        let target_sock = {
            let tgt = self.online_peers.get(&target_id)?;
            if tgt.last_seen.elapsed() > PEER_TIMEOUT {
                return None;
            }
            tgt.public_addr
        };

        let need_auth = {
            let src = self.online_peers.get_mut(&source_id)?;
            if src.public_addr != src_addr {
                // NAT rebinding (es. telefono da Wi-Fi a LTE): il client ha
                // cambiato indirizzo e il suo heartbeat può arrivare fino a
                // 18 s dopo. Aggiorniamo qui l'indirizzo, come fa heartbeat(),
                // così il relay non resta muto fino al battito successivo.
                src.public_addr = src_addr;
                src.public_v4 = to_socket_v4(src_addr);
            }
            !src.authorized_peers.contains(&target_id)
        };
        // Tollerante: se il pairing è stato cancellato da un DisconnectNotify
        // rimasto in volo, lo ricrea purché entrambi i peer siano online.
        // Prima il relay falliva e la sessione cadeva del tutto.
        if need_auth {
            if let Some(src) = self.online_peers.get_mut(&source_id) {
                src.authorized_peers.insert(target_id);
            }
            if let Some(tgt) = self.online_peers.get_mut(&target_id) {
                tgt.authorized_peers.insert(source_id);
            }
        }
        if let Some(src) = self.online_peers.get_mut(&source_id) {
            src.last_seen = Instant::now();
        }
        Some(target_sock)
    }

    pub fn disconnect_pair(&mut self, source_id: u32, target_id: u32) -> Option<SocketAddr> {
        if let Some(src) = self.online_peers.get_mut(&source_id) {
            src.authorized_peers.remove(&target_id);
        }
        if let Some(tgt) = self.online_peers.get_mut(&target_id) {
            tgt.authorized_peers.remove(&source_id);
            return Some(tgt.public_addr);
        }
        None
    }

    pub fn evict_expired(&mut self) -> Vec<u32> {
        let mut expired = Vec::new();
        for peer in self.online_peers.values() {
            if peer.last_seen.elapsed() > PEER_TIMEOUT {
                expired.push(peer.device_id);
            }
        }
        for id in &expired {
            self.online_peers.remove(id);
        }
        expired
    }

    pub fn online_breakdown(&self) -> (usize, usize, usize) {
        let mut hosts = 0usize;
        let mut mobiles = 0usize;
        let mut ctrls = 0usize;
        for peer in self.online_peers.values() {
            match peer.device_type {
                DeviceType::PcHost | DeviceType::HybridDesktop | DeviceType::PhoneHost => {
                    hosts += 1
                }
                DeviceType::MobileController => mobiles += 1,
                DeviceType::PcController => ctrls += 1,
            }
        }
        (hosts, mobiles, ctrls)
    }

    pub fn online_count(&self) -> usize {
        self.online_peers.len()
    }

    pub fn total_registered_ids(&self) -> usize {
        self.token_to_id.len()
    }

    fn load_from_disk(&mut self) {
        let Some(ref path) = self.db_path else { return };
        let Ok(content) = fs::read_to_string(path) else {
            return;
        };
        // Gli ID vengono ricalcolati dal token (non letti dal file): così il
        // file resta solo l'elenco dei dispositivi e lo stesso token ha lo
        // stesso ID su qualsiasi database/server.
        let mut tokens: Vec<[u8; 16]> = Vec::new();
        for line in content.lines() {
            let line = line.trim();
            if line.is_empty() || line.starts_with('#') {
                continue;
            }
            let mut parts = line.split('\t');
            let Some(hex_tok) = parts.next() else {
                continue;
            };
            if let Some(token) = decode_hex16(hex_tok) {
                if !tokens.contains(&token) {
                    tokens.push(token);
                }
            }
        }
        tokens.sort();
        let loaded = !tokens.is_empty();
        for token in tokens {
            self.allocate_id_for_token(token);
        }
        if loaded {
            // Riscrive il file con gli ID deterministici (una volta sola).
            self.save_to_disk();
        }
    }

    fn save_to_disk(&self) {
        let Some(ref path) = self.db_path else { return };
        let tmp_path = temp_db_path(path);
        let Ok(mut file) = fs::File::create(&tmp_path) else {
            return;
        };
        let _ = writeln!(
            file,
            "# Rendez-Vous Persistent Device ID Registry (token_hex\tdevice_id)"
        );
        let mut entries: Vec<(&u32, &[u8; 16])> = self.id_to_token.iter().collect();
        entries.sort_by_key(|(id, _)| *id);
        for (id, token) in entries {
            let _ = writeln!(file, "{}\t{}", encode_hex16(token), id);
        }
        let _ = file.flush();
        drop(file);
        let _ = fs::rename(&tmp_path, path);
    }
}

/// Hash FNV-1a + finalizzazione splitmix64: deterministico, stabile tra
/// versioni e piattaforme, distribuito in modo uniforme sui 9 decimali.
fn derive_device_id(token: &[u8; 16]) -> u32 {
    let mut h: u64 = 0xcbf29ce484222325;
    for &b in token {
        h ^= b as u64;
        h = h.wrapping_mul(0x100000001b3);
    }
    h ^= h >> 30;
    h = h.wrapping_mul(0xbf58476d1ce4e5b9);
    h ^= h >> 27;
    h = h.wrapping_mul(0x94d049bb133111eb);
    h ^= h >> 31;
    MIN_DEVICE_ID + (h % (ID_SPAN as u64)) as u32
}

fn to_socket_v4(addr: SocketAddr) -> SocketAddrV4 {
    match addr {
        SocketAddr::V4(v4) => v4,
        SocketAddr::V6(v6) => {
            let ip = v6.ip().to_ipv4_mapped().unwrap_or(Ipv4Addr::UNSPECIFIED);
            SocketAddrV4::new(ip, v6.port())
        }
    }
}

fn constant_time_eq(a: &[u8; 32], b: &[u8; 32]) -> bool {
    let mut diff = 0u8;
    for i in 0..32 {
        diff |= a[i] ^ b[i];
    }
    diff == 0
}

fn encode_hex16(bytes: &[u8; 16]) -> String {
    let mut s = String::with_capacity(32);
    for &b in bytes {
        use std::fmt::Write;
        let _ = write!(&mut s, "{:02x}", b);
    }
    s
}

fn decode_hex16(s: &str) -> Option<[u8; 16]> {
    if s.len() != 32 {
        return None;
    }
    let mut out = [0u8; 16];
    for i in 0..16 {
        out[i] = u8::from_str_radix(&s[i * 2..i * 2 + 2], 16).ok()?;
    }
    Some(out)
}

fn temp_db_path(path: &Path) -> PathBuf {
    let mut os = path.as_os_str().to_os_string();
    os.push(".tmp");
    PathBuf::from(os)
}
