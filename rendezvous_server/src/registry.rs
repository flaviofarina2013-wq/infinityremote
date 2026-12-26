use crate::protocol::{ConnectErrCode, DeviceType};
use std::collections::hash_map::RandomState;
use std::collections::{HashMap, VecDeque};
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
/// Numero massimo di ID di sessione chiusi ricordati per contabilizzare i
/// pacchetti tardivi e mantenere idempotente la chiusura.
const CLOSED_SESSION_MEMORY: usize = 1024;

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
}

/// Identità della sessione: distinta dalla coppia di dispositivi.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct SessionRecord {
    pub session_id: u32,
    pub conv_id: u32,
    pub source_id: u32,
    pub target_id: u32,
    pub attempt_id: u32,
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
    pub session_id: u32,
    pub attempt_id: u32,
}

/// Esito della verifica di apertura/inoltro relay su una sessione.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RelayCheck {
    Authorized {
        target_sock: SocketAddr,
        conv_id: u32,
        session_id: u32,
    },
    /// Sessione mai esistita (es. pacchetti legacy): nessun inoltro, nessuno scarto.
    AlreadyClosed,
    /// Sessione presente ma non valida (o già chiusa): scartare e contabilizzare.
    Rejected,
}

/// Esito della chiusura centralizzata di una sessione.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CloseOutcome {
    Closed { target_sock: Option<SocketAddr> },
    AlreadyClosed,
    Rejected,
}

/// Sessione revocata da una nuova registrazione dello stesso dispositivo
/// (indirizzo o credenziali cambiati): il server manda DisconnectNotify al
/// destinatario ancora online, anche se la sessione era in P2P.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct DisconnectNotice {
    pub session: SessionRecord,
    pub recipient_id: u32,
    pub recipient_sock: Option<SocketAddr>,
}

pub struct PeerRegistry {
    token_to_id: HashMap<[u8; 16], u32>,
    id_to_token: HashMap<u32, [u8; 16]>,
    online_peers: HashMap<u32, PeerSession>,
    sessions: HashMap<u32, SessionRecord>,
    closed_sessions: VecDeque<u32>,
    closed_pairs: HashMap<u32, (u32, u32)>,
    next_session_id: u32,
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
            sessions: HashMap::new(),
            closed_sessions: VecDeque::new(),
            closed_pairs: HashMap::new(),
            next_session_id: 1,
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
    ) -> Result<(u32, SocketAddrV4, bool, Vec<DisconnectNotice>), u8> {
        let public_v4 = to_socket_v4(src_addr);
        if token.iter().all(|&b| b == 0) {
            return Err(1);
        }

        let newly_allocated = !self.token_to_id.contains_key(&token);
        let device_id = self.allocate_id_for_token(token);
        if newly_allocated {
            self.save_to_disk();
        }

        let session = PeerSession {
            device_id,
            token,
            device_type,
            public_addr: src_addr,
            public_v4,
            lan_addr,
            pass_hash,
            last_seen: Instant::now(),
        };

        // Un rinnovo di presenza (stesso socket, stesse credenziali, stesso
        // token) non revoca nulla. Cambio di indirizzo (nuova istanza, rete o
        // VPN diversa) o di credenziali invalida le sessioni del dispositivo:
        // le sessioni revocate vengono restituite per avvisare i peer, anche
        // quelli collegati in P2P.
        let (address_changed, credentials_changed) = match self.online_peers.get(&device_id) {
            Some(p) => (p.public_addr != src_addr, p.pass_hash != pass_hash),
            None => (false, false),
        };
        let mut notices = Vec::new();
        if address_changed || credentials_changed {
            for record in self.revoke_sessions_involving(device_id) {
                let other_id = if record.source_id == device_id {
                    record.target_id
                } else {
                    record.source_id
                };
                let other_sock = self
                    .online_peers
                    .get(&other_id)
                    .filter(|p| p.last_seen.elapsed() <= PEER_TIMEOUT)
                    .map(|p| p.public_addr);
                notices.push(DisconnectNotice {
                    session: record,
                    recipient_id: other_id,
                    recipient_sock: other_sock,
                });
                notices.push(DisconnectNotice {
                    session: record,
                    recipient_id: device_id,
                    recipient_sock: Some(src_addr),
                });
            }
        }
        self.online_peers.insert(device_id, session);
        Ok((device_id, public_v4, newly_allocated, notices))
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

    /// Stato dei dispositivi chiesti: 0 spento, 1 acceso, 2 in una sessione.
    ///
    /// Risponde solo a chi è registrato, con il suo token e dal suo indirizzo,
    /// e non cambia niente: nessuna sessione, nessun `last_seen` rinnovato.
    pub fn presence(
        &self,
        source_id: u32,
        source_token: [u8; 16],
        src_addr: SocketAddr,
        ids: &[u32],
    ) -> Option<Vec<(u32, u8)>> {
        let source = self.online_peers.get(&source_id)?;
        if source.token != source_token
            || source.public_addr != src_addr
            || source.last_seen.elapsed() > PEER_TIMEOUT
        {
            return None;
        }
        let busy: Vec<u32> = self
            .sessions
            .values()
            .filter(|s| self.session_active(s))
            .flat_map(|s| [s.source_id, s.target_id])
            .collect();
        Some(
            ids.iter()
                .map(|&id| {
                    let online = self
                        .online_peers
                        .get(&id)
                        .is_some_and(|p| p.last_seen.elapsed() <= PEER_TIMEOUT);
                    let state = match (online, busy.contains(&id)) {
                        (false, _) => 0,
                        (true, false) => 1,
                        (true, true) => 2,
                    };
                    (id, state)
                })
                .collect(),
        )
    }

    pub fn initiate_connection(
        &mut self,
        source_id: u32,
        target_id: u32,
        source_token: [u8; 16],
        pass_hash: [u8; 32],
        src_addr: SocketAddr,
        attempt_id: u32,
    ) -> Result<PunchPair, ConnectErrCode> {
        if source_id == target_id {
            return Err(ConnectErrCode::SelfConnect);
        }

        let source_lan = {
            let src = self
                .online_peers
                .get(&source_id)
                .ok_or(ConnectErrCode::UnauthorizedSource)?;
            if src.token != source_token || src.last_seen.elapsed() > PEER_TIMEOUT {
                return Err(ConnectErrCode::UnauthorizedSource);
            }
            src.lan_addr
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

        // Richiesta duplicata (stessi dispositivi e stesso attempt_id):
        // idempotente, restituisce la stessa sessione senza revocarla.
        if let Some(record) = self
            .sessions
            .values()
            .find(|s| {
                s.source_id == source_id && s.target_id == target_id && s.attempt_id == attempt_id
            })
            .copied()
        {
            if let Some(src) = self.online_peers.get_mut(&source_id) {
                src.last_seen = Instant::now();
                src.public_addr = src_addr;
                src.public_v4 = to_socket_v4(src_addr);
            }
            return Ok(PunchPair {
                source_id,
                source_public: to_socket_v4(src_addr),
                source_lan,
                source_sock: src_addr,
                target_id,
                target_public,
                target_lan,
                target_sock,
                conv_id: record.conv_id,
                session_id: record.session_id,
                attempt_id: record.attempt_id,
            });
        }

        // Una sessione attiva (entrambi i peer online) viene preservata: una
        // nuova richiesta riceve Busy. Dopo una chiusura confermata o la
        // scadenza di un peer non c'e' nessuna attesa.
        let has_active_session = self.sessions.values().any(|s| {
            (s.source_id == source_id
                || s.target_id == source_id
                || s.source_id == target_id
                || s.target_id == target_id)
                && self.session_active(s)
        });
        if has_active_session {
            return Err(ConnectErrCode::Busy);
        }

        // Tutte le validazioni sono passate: solo ora si modifica lo stato.
        if let Some(src) = self.online_peers.get_mut(&source_id) {
            src.last_seen = Instant::now();
            src.public_addr = src_addr;
            src.public_v4 = to_socket_v4(src_addr);
        }
        let source_public = to_socket_v4(src_addr);

        // Nessuna sessione attiva: revoca eventuali sessioni scadute residue.
        let _ = self.revoke_sessions_involving(source_id);
        let _ = self.revoke_sessions_involving(target_id);

        let conv_id = self.next_conv_id();
        let session_id = self.allocate_session_id();
        self.sessions.insert(
            session_id,
            SessionRecord {
                session_id,
                conv_id,
                source_id,
                target_id,
                attempt_id,
            },
        );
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
            session_id,
            attempt_id,
        })
    }

    fn allocate_session_id(&mut self) -> u32 {
        loop {
            let candidate = self.next_session_id;
            self.next_session_id = self.next_session_id.wrapping_add(1);
            if candidate != 0
                && !self.sessions.contains_key(&candidate)
                && !self.is_closed(candidate)
            {
                return candidate;
            }
        }
    }

    fn is_closed(&self, session_id: u32) -> bool {
        self.closed_sessions.contains(&session_id)
    }

    fn mark_closed(&mut self, session_id: u32) {
        if session_id == 0 || self.closed_sessions.contains(&session_id) {
            return;
        }
        if self.closed_sessions.len() >= CLOSED_SESSION_MEMORY {
            if let Some(evicted) = self.closed_sessions.pop_front() {
                self.closed_pairs.remove(&evicted);
            }
        }
        self.closed_sessions.push_back(session_id);
    }

    fn revoke_sessions_involving(&mut self, device_id: u32) -> Vec<SessionRecord> {
        let ids: Vec<u32> = self
            .sessions
            .values()
            .filter(|s| s.source_id == device_id || s.target_id == device_id)
            .map(|s| s.session_id)
            .collect();
        let mut revoked = Vec::with_capacity(ids.len());
        for id in ids {
            if let Some(record) = self.sessions.remove(&id) {
                self.closed_pairs
                    .insert(id, (record.source_id, record.target_id));
                self.mark_closed(id);
                revoked.push(record);
            }
        }
        revoked
    }

    fn session_active(&self, session: &SessionRecord) -> bool {
        [session.source_id, session.target_id].iter().all(|id| {
            self.online_peers
                .get(id)
                .map(|p| p.last_seen.elapsed() <= PEER_TIMEOUT)
                .unwrap_or(false)
        })
    }

    /// Verifica un pacchetto di relay contro la sessione corrente.
    ///
    /// - `AlreadyClosed`: sessione mai esistita (es. client v1, session_id 0):
    ///   nessun inoltro e nessun drop.
    /// - `Rejected`: sessione chiusa/scaduta o dati incoerenti: drop e nessuna
    ///   modifica dello stato (in particolare non rinnova `last_seen`).
    /// - `Authorized`: sessione valida; aggiorna solo `last_seen` del mittente.
    fn verify_relay(
        &mut self,
        source_id: u32,
        target_id: u32,
        conv_id: Option<u32>,
        session_id: u32,
        src_addr: SocketAddr,
    ) -> RelayCheck {
        if session_id == 0 {
            return RelayCheck::AlreadyClosed;
        }
        let record = match self.sessions.get(&session_id) {
            Some(record) => *record,
            None => {
                if self.is_closed(session_id) {
                    return RelayCheck::Rejected;
                }
                return RelayCheck::AlreadyClosed;
            }
        };
        let pair_matches = (record.source_id == source_id && record.target_id == target_id)
            || (record.source_id == target_id && record.target_id == source_id);
        if !pair_matches {
            return RelayCheck::Rejected;
        }
        if let Some(expected_conv) = conv_id {
            if record.conv_id != expected_conv {
                return RelayCheck::Rejected;
            }
        }
        let target_sock = match self.online_peers.get(&target_id) {
            Some(peer) if peer.last_seen.elapsed() <= PEER_TIMEOUT => peer.public_addr,
            _ => return RelayCheck::Rejected,
        };
        let sender_valid = match self.online_peers.get(&source_id) {
            Some(peer) => peer.last_seen.elapsed() <= PEER_TIMEOUT && peer.public_addr == src_addr,
            None => false,
        };
        if !sender_valid {
            return RelayCheck::Rejected;
        }
        if let Some(peer) = self.online_peers.get_mut(&source_id) {
            peer.last_seen = Instant::now();
        }
        RelayCheck::Authorized {
            target_sock,
            conv_id: record.conv_id,
            session_id,
        }
    }

    pub fn verify_relay_open(
        &mut self,
        source_id: u32,
        target_id: u32,
        conv_id: u32,
        session_id: u32,
        src_addr: SocketAddr,
    ) -> RelayCheck {
        self.verify_relay(source_id, target_id, Some(conv_id), session_id, src_addr)
    }

    pub fn verify_relay_data(
        &mut self,
        source_id: u32,
        target_id: u32,
        session_id: u32,
        src_addr: SocketAddr,
    ) -> RelayCheck {
        self.verify_relay(source_id, target_id, None, session_id, src_addr)
    }

    pub fn close_session(
        &mut self,
        session_id: u32,
        requester_id: u32,
        other_id: u32,
        src_addr: SocketAddr,
    ) -> CloseOutcome {
        if session_id == 0 {
            return CloseOutcome::AlreadyClosed;
        }
        let record = match self.sessions.get(&session_id) {
            Some(record) => *record,
            None => return CloseOutcome::AlreadyClosed,
        };
        let pair_matches = (record.source_id == requester_id && record.target_id == other_id)
            || (record.source_id == other_id && record.target_id == requester_id);
        if !pair_matches {
            return CloseOutcome::Rejected;
        }
        let requester_valid = match self.online_peers.get(&requester_id) {
            Some(peer) => peer.last_seen.elapsed() <= PEER_TIMEOUT && peer.public_addr == src_addr,
            None => false,
        };
        if !requester_valid {
            return CloseOutcome::Rejected;
        }
        self.sessions.remove(&session_id);
        self.closed_pairs
            .insert(session_id, (record.source_id, record.target_id));
        self.mark_closed(session_id);
        let target_sock = self
            .online_peers
            .get(&other_id)
            .filter(|p| p.last_seen.elapsed() <= PEER_TIMEOUT)
            .map(|p| p.public_addr);
        CloseOutcome::Closed { target_sock }
    }

    /// Conferma di nuovo una revoca gia' eseguita al peer della sessione,
    /// senza ricrearla. Restituisce l'indirizzo da riconfermare, se valido.
    pub fn confirm_closed_target(
        &mut self,
        session_id: u32,
        requester_id: u32,
        other_id: u32,
        src_addr: SocketAddr,
    ) -> Option<SocketAddr> {
        let pair = self.closed_pairs.get(&session_id).copied()?;
        let pair_matches = (pair.0 == requester_id && pair.1 == other_id)
            || (pair.0 == other_id && pair.1 == requester_id);
        if !pair_matches {
            return None;
        }
        let requester_valid = match self.online_peers.get(&requester_id) {
            Some(peer) => peer.last_seen.elapsed() <= PEER_TIMEOUT && peer.public_addr == src_addr,
            None => false,
        };
        if !requester_valid {
            return None;
        }
        self.online_peers
            .get(&other_id)
            .filter(|p| p.last_seen.elapsed() <= PEER_TIMEOUT)
            .map(|p| p.public_addr)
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
            let _ = self.revoke_sessions_involving(*id);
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

    fn assign_existing_id(&mut self, token: [u8; 16], id: u32) -> bool {
        if !(MIN_DEVICE_ID..=MAX_DEVICE_ID).contains(&id) {
            return false;
        }
        if let Some(&existing) = self.token_to_id.get(&token) {
            if existing == id {
                return false;
            }
        }
        if let Some(&other) = self.id_to_token.get(&id) {
            if other != token {
                return false;
            }
        }
        if let Some(old_id) = self.token_to_id.insert(token, id) {
            if old_id != id {
                self.id_to_token.remove(&old_id);
            }
        }
        self.id_to_token.insert(id, token);
        true
    }

    /// Registro nel formato legacy (token_hex\tdevice_id) usato dalle
    /// versioni precedenti nella cartella dell'eseguibile. Serve a mantenere
    /// gli ID già noti agli utenti dopo il passaggio al database in
    /// %ProgramData%: gli ID esistenti non devono cambiare.
    fn merge_legacy_registry(&mut self, db_path: &Path) -> bool {
        let mut candidates: Vec<PathBuf> = vec![PathBuf::from("rendezvous_registry.tsv")];
        if let Ok(exe) = std::env::current_exe() {
            if let Some(dir) = exe.parent() {
                candidates.push(dir.join("rendezvous_registry.tsv"));
            }
        }
        let mut changed = false;
        for legacy in candidates {
            if legacy == db_path {
                continue;
            }
            let Ok(content) = fs::read_to_string(&legacy) else {
                continue;
            };
            for line in content.lines() {
                let line = line.trim();
                if line.is_empty() || line.starts_with('#') {
                    continue;
                }
                let mut parts = line.split('\t');
                let Some(token) = parts.next().and_then(decode_hex16) else {
                    continue;
                };
                let Some(id) = parts.next().and_then(|v| v.trim().parse::<u32>().ok()) else {
                    continue;
                };
                if self.assign_existing_id(token, id) {
                    changed = true;
                }
            }
        }
        changed
    }

    fn load_from_disk(&mut self) {
        let Some(path) = self.db_path.clone() else {
            return;
        };
        let Ok(content) = fs::read_to_string(&path) else {
            return;
        };
        // Prima si conservano gli ID già salvati nel database (sono quelli
        // mostrati agli utenti); per i token senza ID valido si deriva
        // l'ID deterministico dal token.
        let mut entries: Vec<([u8; 16], Option<u32>)> = Vec::new();
        for line in content.lines() {
            let line = line.trim();
            if line.is_empty() || line.starts_with('#') {
                continue;
            }
            let mut parts = line.split('\t');
            let Some(hex_tok) = parts.next() else {
                continue;
            };
            let Some(token) = decode_hex16(hex_tok) else {
                continue;
            };
            let saved_id = parts.next().and_then(|v| v.trim().parse::<u32>().ok());
            entries.push((token, saved_id));
        }
        let loaded = !entries.is_empty();
        for (token, saved_id) in entries {
            if let Some(id) = saved_id {
                if self.assign_existing_id(token, id) {
                    continue;
                }
            }
            if !self.token_to_id.contains_key(&token) {
                self.allocate_id_for_token(token);
            }
        }
        let merged = self.merge_legacy_registry(&path);
        if loaded || merged {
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

#[cfg(test)]
mod tests {
    use super::*;

    const PASS_OPEN: [u8; 32] = [0u8; 32];

    fn addr(port: u16) -> SocketAddr {
        SocketAddr::V4(SocketAddrV4::new(Ipv4Addr::new(192, 168, 1, 10), port))
    }

    fn lan(port: u16) -> SocketAddrV4 {
        SocketAddrV4::new(Ipv4Addr::new(192, 168, 1, 10), port)
    }

    fn token(n: u8) -> [u8; 16] {
        [n; 16]
    }

    fn register(reg: &mut PeerRegistry, tok: u8, port: u16) -> u32 {
        let (id, _, _, _) = reg
            .register_or_refresh(
                token(tok),
                DeviceType::PcHost,
                addr(port),
                lan(port),
                PASS_OPEN,
            )
            .unwrap();
        id
    }

    fn setup() -> (PeerRegistry, u32, u32, PunchPair) {
        let mut reg = PeerRegistry::new(None);
        let dst = register(&mut reg, 2, 2000);
        let src = register(&mut reg, 1, 1000);
        let pair = reg
            .initiate_connection(src, dst, token(1), PASS_OPEN, addr(1000), 7)
            .unwrap();
        (reg, src, dst, pair)
    }

    fn expire_peer(reg: &mut PeerRegistry, id: u32) {
        reg.online_peers.get_mut(&id).unwrap().last_seen =
            Instant::now() - PEER_TIMEOUT - Duration::from_secs(1);
    }

    #[test]
    fn test_presence_states_and_authorization() {
        let (mut reg, src, dst, pair) = setup();
        let idle = register(&mut reg, 3, 3000);
        let gone = register(&mut reg, 4, 4000);
        expire_peer(&mut reg, gone);
        let ask = [dst, idle, gone, 987_654_321];
        let expected = vec![(dst, 2), (idle, 1), (gone, 0), (987_654_321, 0)];
        assert_eq!(
            reg.presence(src, token(1), addr(1000), &ask),
            Some(expected)
        );
        // Token o indirizzo di un altro: nessuna risposta.
        assert_eq!(reg.presence(src, token(2), addr(1000), &ask), None);
        assert_eq!(reg.presence(src, token(1), addr(1001), &ask), None);
        assert_eq!(reg.presence(gone, token(4), addr(4000), &ask), None);

        reg.close_session(pair.session_id, src, dst, addr(1000));
        assert_eq!(
            reg.presence(src, token(1), addr(1000), &[dst]),
            Some(vec![(dst, 1)])
        );
    }

    #[test]
    fn test_close_session_once_then_idempotent() {
        let (mut reg, src, dst, pair) = setup();
        assert_eq!(
            reg.close_session(pair.session_id, src, dst, addr(1000)),
            CloseOutcome::Closed {
                target_sock: Some(addr(2000))
            }
        );
        assert_eq!(
            reg.close_session(pair.session_id, src, dst, addr(1000)),
            CloseOutcome::AlreadyClosed
        );
        assert_eq!(
            reg.close_session(pair.session_id, dst, src, addr(2000)),
            CloseOutcome::AlreadyClosed
        );
    }

    #[test]
    fn test_close_session_with_expired_peer_has_no_target_sock() {
        let (mut reg, src, dst, pair) = setup();
        expire_peer(&mut reg, dst);
        assert_eq!(
            reg.close_session(pair.session_id, src, dst, addr(1000)),
            CloseOutcome::Closed { target_sock: None }
        );
    }

    #[test]
    fn test_close_session_rejects_wrong_requester_or_addr() {
        let (mut reg, src, dst, pair) = setup();
        let other = register(&mut reg, 3, 3000);
        assert_eq!(
            reg.close_session(pair.session_id, other, dst, addr(3000)),
            CloseOutcome::Rejected
        );
        assert_eq!(
            reg.close_session(pair.session_id, src, dst, addr(1999)),
            CloseOutcome::Rejected
        );
        assert_eq!(
            reg.close_session(pair.session_id, src, other, addr(1000)),
            CloseOutcome::Rejected
        );
        // La sessione valida resta aperta dopo i tentativi scartati.
        assert!(reg.sessions.contains_key(&pair.session_id));
    }

    #[test]
    fn test_zero_session_id_is_already_closed() {
        let (mut reg, src, dst, _) = setup();
        assert_eq!(
            reg.verify_relay_open(src, dst, 1, 0, addr(1000)),
            RelayCheck::AlreadyClosed
        );
        assert_eq!(
            reg.verify_relay_data(src, dst, 0, addr(1000)),
            RelayCheck::AlreadyClosed
        );
        assert_eq!(
            reg.close_session(0, src, dst, addr(1000)),
            CloseOutcome::AlreadyClosed
        );
    }

    #[test]
    fn test_tombstone_is_rejected_and_never_forwarded() {
        let (mut reg, src, dst, pair) = setup();
        let _ = reg.close_session(pair.session_id, src, dst, addr(1000));
        assert_eq!(
            reg.verify_relay_open(src, dst, pair.conv_id, pair.session_id, addr(1000)),
            RelayCheck::Rejected
        );
        assert_eq!(
            reg.verify_relay_data(src, dst, pair.session_id, addr(1000)),
            RelayCheck::Rejected
        );
        assert_eq!(
            reg.verify_relay_data(dst, src, pair.session_id, addr(2000)),
            RelayCheck::Rejected
        );
    }

    #[test]
    fn test_second_connection_after_close_gets_new_session_and_old_is_rejected() {
        let (mut reg, src, dst, first) = setup();
        let _ = reg.close_session(first.session_id, src, dst, addr(1000));
        let second = reg
            .initiate_connection(src, dst, token(1), PASS_OPEN, addr(1000), 8)
            .unwrap();
        assert_ne!(first.session_id, second.session_id);
        assert_eq!(
            reg.verify_relay_data(src, dst, first.session_id, addr(1000)),
            RelayCheck::Rejected
        );
        assert_eq!(
            reg.verify_relay_data(src, dst, second.session_id, addr(1000)),
            RelayCheck::Authorized {
                target_sock: addr(2000),
                conv_id: second.conv_id,
                session_id: second.session_id
            }
        );
        // La chiusura tardiva della vecchia sessione non tocca la nuova.
        assert_eq!(
            reg.close_session(first.session_id, src, dst, addr(1000)),
            CloseOutcome::AlreadyClosed
        );
        assert!(reg.sessions.contains_key(&second.session_id));
    }

    #[test]
    fn test_reconnect_after_close_works_with_reverse_pair() {
        let (mut reg, src, dst, first) = setup();
        let _ = reg.close_session(first.session_id, dst, src, addr(2000));
        let second = reg
            .initiate_connection(dst, src, token(2), PASS_OPEN, addr(2000), 8)
            .unwrap();
        assert_eq!(
            reg.verify_relay_open(dst, src, second.conv_id, second.session_id, addr(2000)),
            RelayCheck::Authorized {
                target_sock: addr(1000),
                conv_id: second.conv_id,
                session_id: second.session_id
            }
        );
        assert_eq!(
            reg.verify_relay_data(src, dst, second.session_id, addr(1000)),
            RelayCheck::Authorized {
                target_sock: addr(2000),
                conv_id: second.conv_id,
                session_id: second.session_id
            }
        );
        assert_eq!(
            reg.verify_relay_data(src, dst, first.session_id, addr(1000)),
            RelayCheck::Rejected
        );
    }

    #[test]
    fn test_relay_rejects_wrong_conv_wrong_pair_wrong_sender() {
        let (mut reg, src, dst, pair) = setup();
        let other = register(&mut reg, 3, 3000);
        assert_eq!(
            reg.verify_relay_open(src, dst, pair.conv_id ^ 1, pair.session_id, addr(1000)),
            RelayCheck::Rejected
        );
        assert_eq!(
            reg.verify_relay_open(src, other, pair.conv_id, pair.session_id, addr(1000)),
            RelayCheck::Rejected
        );
        assert_eq!(
            reg.verify_relay_data(src, dst, pair.session_id, addr(1999)),
            RelayCheck::Rejected
        );
        assert_eq!(
            reg.verify_relay_data(other, dst, pair.session_id, addr(3000)),
            RelayCheck::Rejected
        );
    }

    #[test]
    fn test_relay_requires_active_sender_and_target() {
        let (mut reg, src, dst, pair) = setup();
        expire_peer(&mut reg, src);
        assert_eq!(
            reg.verify_relay_data(src, dst, pair.session_id, addr(1000)),
            RelayCheck::Rejected
        );
        reg.heartbeat(src, addr(1000));
        expire_peer(&mut reg, dst);
        assert_eq!(
            reg.verify_relay_data(src, dst, pair.session_id, addr(1000)),
            RelayCheck::Rejected
        );
    }

    #[test]
    fn test_rejected_data_does_not_renew_last_seen() {
        let (mut reg, src, dst, first) = setup();
        // Chiusura confermata e nuova sessione con nuovo attempt: la vecchia
        // resta chiusa, la nuova e' valida.
        let _ = reg.close_session(first.session_id, src, dst, addr(1000));
        let second = reg
            .initiate_connection(src, dst, token(1), PASS_OPEN, addr(1000), 8)
            .unwrap();
        let old_seen = Instant::now() - Duration::from_secs(30);
        reg.online_peers.get_mut(&src).unwrap().last_seen = old_seen;
        assert_eq!(
            reg.verify_relay_data(src, dst, first.session_id, addr(1000)),
            RelayCheck::Rejected
        );
        assert_eq!(reg.online_peers.get(&src).unwrap().last_seen, old_seen);
        // Un pacchetto valido rinnova solo il mittente.
        let target_seen = reg.online_peers.get(&dst).unwrap().last_seen;
        assert!(matches!(
            reg.verify_relay_data(src, dst, second.session_id, addr(1000)),
            RelayCheck::Authorized { .. }
        ));
        assert!(reg.online_peers.get(&src).unwrap().last_seen > old_seen);
        assert_eq!(reg.online_peers.get(&dst).unwrap().last_seen, target_seen);
    }

    #[test]
    fn test_register_refresh_keeps_same_socket_and_revokes_new_socket() {
        let (mut reg, src, dst, pair) = setup();
        // Rinnovo periodico dallo stesso socket: la sessione resta attiva.
        let _ = reg
            .register_or_refresh(
                token(2),
                DeviceType::PcHost,
                addr(2000),
                lan(2000),
                PASS_OPEN,
            )
            .unwrap();
        assert!(matches!(
            reg.verify_relay_data(src, dst, pair.session_id, addr(1000)),
            RelayCheck::Authorized { .. }
        ));
        // Rinnovo del controller da un socket diverso: sessione revocata.
        let _ = reg
            .register_or_refresh(
                token(1),
                DeviceType::PcController,
                addr(1001),
                lan(1001),
                PASS_OPEN,
            )
            .unwrap();
        assert_eq!(
            reg.verify_relay_data(src, dst, pair.session_id, addr(1001)),
            RelayCheck::Rejected
        );
    }

    #[test]
    fn test_evict_expired_revokes_sessions() {
        let (mut reg, src, dst, pair) = setup();
        expire_peer(&mut reg, dst);
        let expired = reg.evict_expired();
        assert_eq!(expired, vec![dst]);
        assert_eq!(
            reg.verify_relay_data(src, dst, pair.session_id, addr(1000)),
            RelayCheck::Rejected
        );
    }
    #[test]
    fn test_duplicate_connect_request_is_idempotent() {
        let (mut reg, src, dst, first) = setup();
        let dup = reg
            .initiate_connection(src, dst, token(1), PASS_OPEN, addr(1000), 7)
            .unwrap();
        assert_eq!(dup.session_id, first.session_id);
        assert_eq!(dup.conv_id, first.conv_id);
        assert!(matches!(
            reg.verify_relay_data(src, dst, first.session_id, addr(1000)),
            RelayCheck::Authorized { .. }
        ));
    }

    #[test]
    fn test_new_request_while_active_is_rejected_and_keeps_session() {
        let (mut reg, src, dst, first) = setup();
        let res = reg.initiate_connection(src, dst, token(1), PASS_OPEN, addr(1000), 8);
        assert!(res.is_err());
        assert!(matches!(
            reg.verify_relay_data(src, dst, first.session_id, addr(1000)),
            RelayCheck::Authorized { .. }
        ));
        assert!(matches!(
            reg.verify_relay_open(src, dst, first.conv_id, first.session_id, addr(1000)),
            RelayCheck::Authorized { .. }
        ));
    }

    #[test]
    fn test_second_controller_rejected_until_confirmed_close() {
        let (mut reg, src, dst, first) = setup();
        let ctrl2 = register(&mut reg, 3, 3000);
        let res = reg.initiate_connection(ctrl2, dst, token(3), PASS_OPEN, addr(3000), 9);
        assert!(res.is_err());
        assert!(matches!(
            reg.verify_relay_data(src, dst, first.session_id, addr(1000)),
            RelayCheck::Authorized { .. }
        ));
        let _ = reg.close_session(first.session_id, src, dst, addr(1000));
        let second = reg
            .initiate_connection(ctrl2, dst, token(3), PASS_OPEN, addr(3000), 9)
            .unwrap();
        assert!(matches!(
            reg.verify_relay_data(ctrl2, dst, second.session_id, addr(3000)),
            RelayCheck::Authorized { .. }
        ));
    }

    #[test]
    fn test_expired_session_does_not_block_new_connection() {
        let (mut reg, src, dst, _first) = setup();
        expire_peer(&mut reg, src);
        let expired = reg.evict_expired();
        assert_eq!(expired, vec![src]);
        let ctrl3 = register(&mut reg, 4, 4000);
        let pair = reg
            .initiate_connection(ctrl3, dst, token(4), PASS_OPEN, addr(4000), 11)
            .unwrap();
        assert!(matches!(
            reg.verify_relay_data(ctrl3, dst, pair.session_id, addr(4000)),
            RelayCheck::Authorized { .. }
        ));
    }

    #[test]
    fn test_register_address_change_reports_disconnect_notices() {
        let (mut reg, src, dst, pair) = setup();
        let (_, _, _, notices) = reg
            .register_or_refresh(
                token(1),
                DeviceType::PcController,
                addr(1001),
                lan(1001),
                PASS_OPEN,
            )
            .unwrap();
        assert_eq!(notices.len(), 2);
        assert!(notices
            .iter()
            .any(|n| n.recipient_id == dst && n.recipient_sock == Some(addr(2000))));
        assert!(notices
            .iter()
            .any(|n| n.recipient_id == src && n.recipient_sock == Some(addr(1001))));
        assert!(notices
            .iter()
            .all(|n| n.session.session_id == pair.session_id));
    }

    #[test]
    fn test_register_credentials_change_revokes_sessions() {
        let (mut reg, src, dst, pair) = setup();
        let _ = reg
            .register_or_refresh(
                token(1),
                DeviceType::PcController,
                addr(1000),
                lan(1000),
                [9u8; 32],
            )
            .unwrap();
        assert_eq!(
            reg.verify_relay_data(src, dst, pair.session_id, addr(1000)),
            RelayCheck::Rejected
        );
    }
}
