use std::net::{Ipv4Addr, SocketAddrV4};

pub const MAGIC: [u8; 2] = [0x52, 0x56]; // "RV"
pub const PROTOCOL_VERSION: u8 = 0x02;
pub const LEGACY_PROTOCOL_VERSION: u8 = 0x01;
pub const HEADER_LEN: usize = 4;
pub const MAX_PACKET_SIZE: usize = 1500;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(u8)]
pub enum DeviceType {
    PcHost = 1,
    MobileController = 2,
    PcController = 3,
    HybridDesktop = 4,
    PhoneHost = 5,
}

impl DeviceType {
    pub fn from_u8(v: u8) -> Option<Self> {
        match v {
            1 => Some(Self::PcHost),
            2 => Some(Self::MobileController),
            3 => Some(Self::PcController),
            4 => Some(Self::HybridDesktop),
            5 => Some(Self::PhoneHost),
            _ => None,
        }
    }

    pub fn label(self) -> &'static str {
        match self {
            Self::PcHost => "PC-HOST",
            Self::MobileController => "MOBILE",
            Self::PcController => "PC-CTRL",
            Self::HybridDesktop => "PC-HYBRID",
            Self::PhoneHost => "PHONE-HOST",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(u8)]
pub enum ConnectErrCode {
    PeerOffline = 1,
    InvalidPassword = 2,
    UnauthorizedSource = 3,
    SelfConnect = 4,
    UpdateRequired = 5,
    /// Sessione gia' attiva su uno dei due dispositivi: preservata, il nuovo
    /// richiedente riceve un rifiuto esplicito senza revocare quella valida.
    Busy = 6,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(u8)]
pub enum PunchRole {
    Host = 1,
    Client = 2,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Packet<'a> {
    /// 0x01: [token:16][device_type:1][lan_ip:4][lan_port:2][pass_hash:32] (55 bytes payload)
    RegisterReq {
        token: [u8; 16],
        device_type: DeviceType,
        lan_addr: SocketAddrV4,
        pass_hash: [u8; 32],
    },
    /// 0x02: [assigned_id:4][pub_ip:4][pub_port:2][status:1][instance_id:8] (11 bytes payload + optional instance_id)
    RegisterAck {
        assigned_id: u32,
        public_addr: SocketAddrV4,
        status: u8,
        instance_id: u64,
    },
    /// 0x03: [device_id:4][timestamp_ms:8] (12 bytes payload)
    HeartbeatPing { device_id: u32, timestamp_ms: u64 },
    /// 0x04: [timestamp_ms:8][online_peers:4] (12 bytes payload)
    HeartbeatPong {
        timestamp_ms: u64,
        online_peers: u32,
    },
    /// 0x05: [source_id:4][target_id:4][token:16][pass_hash:32][attempt_id:4] (56 bytes payload + optional attempt_id)
    ConnectReq {
        source_id: u32,
        target_id: u32,
        token: [u8; 16],
        pass_hash: [u8; 32],
        attempt_id: u32,
    },
    /// 0x06 v2: [peer_id:4][peer_pub:6][peer_lan:6][conv_id:4][session_id:4][role:1][attempt_id:4] (25 bytes payload + optional attempt_id)
    /// 0x06 v1: [peer_id:4][peer_pub:6][peer_lan:6][conv_id:4][role:1] (21 bytes payload, session_id = 0)
    PunchInit {
        peer_id: u32,
        peer_public: SocketAddrV4,
        peer_lan: SocketAddrV4,
        conv_id: u32,
        session_id: u32,
        role: PunchRole,
        attempt_id: u32,
    },
    /// 0x07 v2: [target_id:4][err_code:1][attempt_id:4] (9 bytes payload)
    /// 0x07 v1: [target_id:4][err_code:1] (5 bytes payload, attempt_id = 0)
    ConnectErr {
        target_id: u32,
        err_code: ConnectErrCode,
        attempt_id: u32,
    },
    /// 0x08 v2: [source_id:4][target_id:4][conv_id:4][session_id:4] (16 bytes payload)
    /// 0x08 v1: [source_id:4][target_id:4][conv_id:4] (12 bytes payload, session_id = 0)
    RelayOpenReq {
        source_id: u32,
        target_id: u32,
        conv_id: u32,
        session_id: u32,
    },
    /// 0x09 v2: [peer_id:4][conv_id:4][session_id:4][status:1] (13 bytes payload)
    /// 0x09 v1: [peer_id:4][conv_id:4][status:1] (9 bytes payload, session_id = 0)
    RelayOpenAck {
        peer_id: u32,
        conv_id: u32,
        session_id: u32,
        status: u8,
    },
    /// 0x10 v2: [source_id:4][target_id:4][session_id:4][kcp_frame...] (12+ bytes payload)
    /// 0x10 v1: [source_id:4][target_id:4][kcp_frame...] (8+ bytes payload, session_id = 0)
    RelayKcpData {
        source_id: u32,
        target_id: u32,
        session_id: u32,
        kcp_frame: &'a [u8],
    },
    /// 0x11 v2: [source_id:4][target_id:4][session_id:4] (12 bytes payload)
    /// 0x11 v1: [source_id:4][target_id:4] (8 bytes payload, session_id = 0)
    DisconnectNotify {
        source_id: u32,
        target_id: u32,
        session_id: u32,
    },
    /// 0x12: LAN discovery request (empty payload)
    DiscoverReq,
    /// 0x13: [server_port:2] (2 bytes payload)
    DiscoverAck { server_port: u16 },
    /// 0x14: [source_id:4][token:16][count:1][device_id:4]*count (21+ bytes payload)
    /// Chi è acceso, per la rubrica. Solo per un dispositivo registrato.
    PresenceReq {
        source_id: u32,
        token: [u8; 16],
        ids: Vec<u32>,
    },
    /// 0x15: [count:1]([device_id:4][state:1])*count, state 0 = spento,
    /// 1 = acceso, 2 = in una sessione
    PresenceAck { states: Vec<(u32, u8)> },
}

/// Dispositivi al massimo in una sola domanda di presenza.
pub const MAX_PRESENCE_IDS: usize = 64;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ProtocolError {
    TooShort,
    BadMagic,
    UnsupportedVersion(u8),
    UnknownOpcode(u8),
    InvalidPayload,
}

pub fn format_device_id(id: u32) -> String {
    let a = id / 1_000_000;
    let b = (id / 1_000) % 1_000;
    let c = id % 1_000;
    format!("{:03} {:03} {:03}", a, b, c)
}

fn read_u32(buf: &[u8], offset: usize) -> u32 {
    u32::from_be_bytes([
        buf[offset],
        buf[offset + 1],
        buf[offset + 2],
        buf[offset + 3],
    ])
}

fn read_u64(buf: &[u8], offset: usize) -> u64 {
    u64::from_be_bytes([
        buf[offset],
        buf[offset + 1],
        buf[offset + 2],
        buf[offset + 3],
        buf[offset + 4],
        buf[offset + 5],
        buf[offset + 6],
        buf[offset + 7],
    ])
}

fn read_u16(buf: &[u8], offset: usize) -> u16 {
    u16::from_be_bytes([buf[offset], buf[offset + 1]])
}

fn read_sockv4(buf: &[u8], offset: usize) -> SocketAddrV4 {
    let ip = Ipv4Addr::new(
        buf[offset],
        buf[offset + 1],
        buf[offset + 2],
        buf[offset + 3],
    );
    let port = read_u16(buf, offset + 4);
    SocketAddrV4::new(ip, port)
}

/// Parses a packet and also returns the protocol version found on the wire.
/// Accepts v0x02 and legacy v0x01 (session_id = 0).
pub fn parse_packet_versioned(buf: &[u8]) -> Result<(Packet<'_>, u8), ProtocolError> {
    if buf.len() < HEADER_LEN {
        return Err(ProtocolError::TooShort);
    }
    if buf[0..2] != MAGIC {
        return Err(ProtocolError::BadMagic);
    }
    let version = buf[2];
    if version != PROTOCOL_VERSION && version != LEGACY_PROTOCOL_VERSION {
        return Err(ProtocolError::UnsupportedVersion(version));
    }
    let legacy = version == LEGACY_PROTOCOL_VERSION;
    let opcode = buf[3];
    let payload = &buf[HEADER_LEN..];

    let packet = match opcode {
        0x01 => {
            if payload.len() < 55 {
                return Err(ProtocolError::InvalidPayload);
            }
            let mut token = [0u8; 16];
            token.copy_from_slice(&payload[0..16]);
            let device_type =
                DeviceType::from_u8(payload[16]).ok_or(ProtocolError::InvalidPayload)?;
            let lan_addr = read_sockv4(payload, 17);
            let mut pass_hash = [0u8; 32];
            pass_hash.copy_from_slice(&payload[23..55]);
            Packet::RegisterReq {
                token,
                device_type,
                lan_addr,
                pass_hash,
            }
        }
        0x02 => {
            if payload.len() < 11 {
                return Err(ProtocolError::InvalidPayload);
            }
            let assigned_id = read_u32(payload, 0);
            let public_addr = read_sockv4(payload, 4);
            let status = payload[10];
            let instance_id = if payload.len() >= 19 {
                read_u64(payload, 11)
            } else {
                0
            };
            Packet::RegisterAck {
                assigned_id,
                public_addr,
                status,
                instance_id,
            }
        }
        0x03 => {
            if payload.len() < 12 {
                return Err(ProtocolError::InvalidPayload);
            }
            Packet::HeartbeatPing {
                device_id: read_u32(payload, 0),
                timestamp_ms: read_u64(payload, 4),
            }
        }
        0x04 => {
            if payload.len() < 12 {
                return Err(ProtocolError::InvalidPayload);
            }
            Packet::HeartbeatPong {
                timestamp_ms: read_u64(payload, 0),
                online_peers: read_u32(payload, 8),
            }
        }
        0x05 => {
            if payload.len() < 56 {
                return Err(ProtocolError::InvalidPayload);
            }
            let source_id = read_u32(payload, 0);
            let target_id = read_u32(payload, 4);
            let mut token = [0u8; 16];
            token.copy_from_slice(&payload[8..24]);
            let mut pass_hash = [0u8; 32];
            pass_hash.copy_from_slice(&payload[24..56]);
            let attempt_id = if payload.len() >= 60 {
                read_u32(payload, 56)
            } else {
                0
            };
            Packet::ConnectReq {
                source_id,
                target_id,
                token,
                pass_hash,
                attempt_id,
            }
        }
        0x06 => {
            let min_len = if legacy { 21 } else { 25 };
            if payload.len() < min_len {
                return Err(ProtocolError::InvalidPayload);
            }
            let peer_id = read_u32(payload, 0);
            let peer_public = read_sockv4(payload, 4);
            let peer_lan = read_sockv4(payload, 10);
            let conv_id = read_u32(payload, 16);
            let (session_id, role_byte) = if legacy {
                (0, payload[20])
            } else {
                (read_u32(payload, 20), payload[24])
            };
            let role = match role_byte {
                1 => PunchRole::Host,
                2 => PunchRole::Client,
                _ => return Err(ProtocolError::InvalidPayload),
            };
            let attempt_id = if !legacy && payload.len() >= 29 {
                read_u32(payload, 25)
            } else {
                0
            };
            Packet::PunchInit {
                peer_id,
                peer_public,
                peer_lan,
                conv_id,
                session_id,
                role,
                attempt_id,
            }
        }
        0x07 => {
            if payload.len() < 5 {
                return Err(ProtocolError::InvalidPayload);
            }
            let target_id = read_u32(payload, 0);
            let err_code = match payload[4] {
                1 => ConnectErrCode::PeerOffline,
                2 => ConnectErrCode::InvalidPassword,
                3 => ConnectErrCode::UnauthorizedSource,
                4 => ConnectErrCode::SelfConnect,
                5 => ConnectErrCode::UpdateRequired,
                6 => ConnectErrCode::Busy,
                _ => return Err(ProtocolError::InvalidPayload),
            };
            let attempt_id = if !legacy && payload.len() >= 9 {
                read_u32(payload, 5)
            } else {
                0
            };
            Packet::ConnectErr {
                target_id,
                err_code,
                attempt_id,
            }
        }
        0x08 => {
            let min_len = if legacy { 12 } else { 16 };
            if payload.len() < min_len {
                return Err(ProtocolError::InvalidPayload);
            }
            let session_id = if legacy { 0 } else { read_u32(payload, 12) };
            Packet::RelayOpenReq {
                source_id: read_u32(payload, 0),
                target_id: read_u32(payload, 4),
                conv_id: read_u32(payload, 8),
                session_id,
            }
        }
        0x09 => {
            let min_len = if legacy { 9 } else { 13 };
            if payload.len() < min_len {
                return Err(ProtocolError::InvalidPayload);
            }
            let (session_id, status) = if legacy {
                (0, payload[8])
            } else {
                (read_u32(payload, 8), payload[12])
            };
            Packet::RelayOpenAck {
                peer_id: read_u32(payload, 0),
                conv_id: read_u32(payload, 4),
                session_id,
                status,
            }
        }
        0x10 => {
            let (min_len, frame_offset) = if legacy { (9, 8) } else { (13, 12) };
            if payload.len() < min_len {
                return Err(ProtocolError::InvalidPayload);
            }
            let session_id = if legacy { 0 } else { read_u32(payload, 8) };
            Packet::RelayKcpData {
                source_id: read_u32(payload, 0),
                target_id: read_u32(payload, 4),
                session_id,
                kcp_frame: &payload[frame_offset..],
            }
        }
        0x11 => {
            let min_len = if legacy { 8 } else { 12 };
            if payload.len() < min_len {
                return Err(ProtocolError::InvalidPayload);
            }
            let session_id = if legacy { 0 } else { read_u32(payload, 8) };
            Packet::DisconnectNotify {
                source_id: read_u32(payload, 0),
                target_id: read_u32(payload, 4),
                session_id,
            }
        }
        0x12 => Packet::DiscoverReq,
        0x13 => {
            if payload.len() < 2 {
                return Err(ProtocolError::InvalidPayload);
            }
            Packet::DiscoverAck {
                server_port: read_u16(payload, 0),
            }
        }
        0x14 => {
            let count = *payload.get(20).ok_or(ProtocolError::InvalidPayload)? as usize;
            if count == 0 || count > MAX_PRESENCE_IDS || payload.len() < 21 + count * 4 {
                return Err(ProtocolError::InvalidPayload);
            }
            let mut token = [0u8; 16];
            token.copy_from_slice(&payload[4..20]);
            Packet::PresenceReq {
                source_id: read_u32(payload, 0),
                token,
                ids: (0..count).map(|i| read_u32(payload, 21 + i * 4)).collect(),
            }
        }
        0x15 => {
            let count = *payload.first().ok_or(ProtocolError::InvalidPayload)? as usize;
            if payload.len() < 1 + count * 5 {
                return Err(ProtocolError::InvalidPayload);
            }
            Packet::PresenceAck {
                states: (0..count)
                    .map(|i| (read_u32(payload, 1 + i * 5), payload[5 + i * 5]))
                    .collect(),
            }
        }
        other => return Err(ProtocolError::UnknownOpcode(other)),
    };
    Ok((packet, version))
}

#[cfg(test)]
pub fn parse_packet(buf: &[u8]) -> Result<Packet<'_>, ProtocolError> {
    parse_packet_versioned(buf).map(|(pkt, _)| pkt)
}

fn write_sockv4(out: &mut Vec<u8>, addr: SocketAddrV4) {
    out.extend_from_slice(&addr.ip().octets());
    out.extend_from_slice(&addr.port().to_be_bytes());
}

/// Encodes a packet in the current protocol version (0x02).
pub fn encode_packet(pkt: &Packet<'_>, out: &mut Vec<u8>) {
    encode_packet_version(pkt, PROTOCOL_VERSION, out);
}

/// Encodes a packet in the requested protocol version.
/// Version 0x01 writes legacy layouts without session_id; any other value writes v0x02.
pub fn encode_packet_version(pkt: &Packet<'_>, version: u8, out: &mut Vec<u8>) {
    let legacy = version == LEGACY_PROTOCOL_VERSION;
    out.clear();
    out.extend_from_slice(&MAGIC);
    out.push(if legacy {
        LEGACY_PROTOCOL_VERSION
    } else {
        PROTOCOL_VERSION
    });

    match pkt {
        Packet::RegisterReq {
            token,
            device_type,
            lan_addr,
            pass_hash,
        } => {
            out.push(0x01);
            out.extend_from_slice(token);
            out.push(*device_type as u8);
            write_sockv4(out, *lan_addr);
            out.extend_from_slice(pass_hash);
        }
        Packet::RegisterAck {
            assigned_id,
            public_addr,
            status,
            instance_id,
        } => {
            out.push(0x02);
            out.extend_from_slice(&assigned_id.to_be_bytes());
            write_sockv4(out, *public_addr);
            out.push(*status);
            out.extend_from_slice(&instance_id.to_be_bytes());
        }
        Packet::HeartbeatPing {
            device_id,
            timestamp_ms,
        } => {
            out.push(0x03);
            out.extend_from_slice(&device_id.to_be_bytes());
            out.extend_from_slice(&timestamp_ms.to_be_bytes());
        }
        Packet::HeartbeatPong {
            timestamp_ms,
            online_peers,
        } => {
            out.push(0x04);
            out.extend_from_slice(&timestamp_ms.to_be_bytes());
            out.extend_from_slice(&online_peers.to_be_bytes());
        }
        Packet::ConnectReq {
            source_id,
            target_id,
            token,
            pass_hash,
            attempt_id,
        } => {
            out.push(0x05);
            out.extend_from_slice(&source_id.to_be_bytes());
            out.extend_from_slice(&target_id.to_be_bytes());
            out.extend_from_slice(token);
            out.extend_from_slice(pass_hash);
            out.extend_from_slice(&attempt_id.to_be_bytes());
        }
        Packet::PunchInit {
            peer_id,
            peer_public,
            peer_lan,
            conv_id,
            session_id,
            role,
            attempt_id,
        } => {
            out.push(0x06);
            out.extend_from_slice(&peer_id.to_be_bytes());
            write_sockv4(out, *peer_public);
            write_sockv4(out, *peer_lan);
            out.extend_from_slice(&conv_id.to_be_bytes());
            if !legacy {
                out.extend_from_slice(&session_id.to_be_bytes());
            }
            out.push(*role as u8);
            if !legacy {
                out.extend_from_slice(&attempt_id.to_be_bytes());
            }
        }
        Packet::ConnectErr {
            target_id,
            err_code,
            attempt_id,
        } => {
            out.push(0x07);
            out.extend_from_slice(&target_id.to_be_bytes());
            out.push(*err_code as u8);
            if !legacy {
                out.extend_from_slice(&attempt_id.to_be_bytes());
            }
        }
        Packet::RelayOpenReq {
            source_id,
            target_id,
            conv_id,
            session_id,
        } => {
            out.push(0x08);
            out.extend_from_slice(&source_id.to_be_bytes());
            out.extend_from_slice(&target_id.to_be_bytes());
            out.extend_from_slice(&conv_id.to_be_bytes());
            if !legacy {
                out.extend_from_slice(&session_id.to_be_bytes());
            }
        }
        Packet::RelayOpenAck {
            peer_id,
            conv_id,
            session_id,
            status,
        } => {
            out.push(0x09);
            out.extend_from_slice(&peer_id.to_be_bytes());
            out.extend_from_slice(&conv_id.to_be_bytes());
            if !legacy {
                out.extend_from_slice(&session_id.to_be_bytes());
            }
            out.push(*status);
        }
        Packet::RelayKcpData {
            source_id,
            target_id,
            session_id,
            kcp_frame,
        } => {
            out.push(0x10);
            out.extend_from_slice(&source_id.to_be_bytes());
            out.extend_from_slice(&target_id.to_be_bytes());
            if !legacy {
                out.extend_from_slice(&session_id.to_be_bytes());
            }
            out.extend_from_slice(kcp_frame);
        }
        Packet::DisconnectNotify {
            source_id,
            target_id,
            session_id,
        } => {
            out.push(0x11);
            out.extend_from_slice(&source_id.to_be_bytes());
            out.extend_from_slice(&target_id.to_be_bytes());
            if !legacy {
                out.extend_from_slice(&session_id.to_be_bytes());
            }
        }
        Packet::DiscoverReq => {
            out.push(0x12);
        }
        Packet::DiscoverAck { server_port } => {
            out.push(0x13);
            out.extend_from_slice(&server_port.to_be_bytes());
        }
        Packet::PresenceReq {
            source_id,
            token,
            ids,
        } => {
            out.push(0x14);
            out.extend_from_slice(&source_id.to_be_bytes());
            out.extend_from_slice(token);
            out.push(ids.len() as u8);
            for id in ids {
                out.extend_from_slice(&id.to_be_bytes());
            }
        }
        Packet::PresenceAck { states } => {
            out.push(0x15);
            out.push(states.len() as u8);
            for (id, state) in states {
                out.extend_from_slice(&id.to_be_bytes());
                out.push(*state);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn pub_addr() -> SocketAddrV4 {
        SocketAddrV4::new(Ipv4Addr::new(203, 0, 113, 10), 40000)
    }

    fn lan_addr() -> SocketAddrV4 {
        SocketAddrV4::new(Ipv4Addr::new(192, 168, 1, 20), 5000)
    }

    #[test]
    fn test_presence_roundtrip_and_limits() {
        let mut out = Vec::new();
        let req = Packet::PresenceReq {
            source_id: 123_456_789,
            token: [7; 16],
            ids: vec![111_111_111, 222_222_222],
        };
        encode_packet(&req, &mut out);
        assert_eq!(out.len(), HEADER_LEN + 21 + 8);
        assert_eq!(parse_packet(&out).unwrap(), req);
        // Più dispositivi dichiarati di quanti ce ne siano davvero.
        out[HEADER_LEN + 20] = 3;
        assert_eq!(parse_packet(&out), Err(ProtocolError::InvalidPayload));
        out[HEADER_LEN + 20] = 0;
        assert_eq!(parse_packet(&out), Err(ProtocolError::InvalidPayload));

        let ack = Packet::PresenceAck {
            states: vec![(111_111_111, 1), (222_222_222, 2)],
        };
        encode_packet(&ack, &mut out);
        assert_eq!(parse_packet(&out).unwrap(), ack);

        let many = Packet::PresenceReq {
            source_id: 1,
            token: [7; 16],
            ids: vec![1; MAX_PRESENCE_IDS + 1],
        };
        encode_packet(&many, &mut out);
        assert_eq!(parse_packet(&out), Err(ProtocolError::InvalidPayload));
    }

    #[test]
    fn test_v2_roundtrip_with_session_id() {
        let punch = Packet::PunchInit {
            peer_id: 0x0001_0203,
            peer_public: pub_addr(),
            peer_lan: lan_addr(),
            conv_id: 0xAABB_CCDD,
            session_id: 0x1122_3344,
            role: PunchRole::Host,
            attempt_id: 0x0102_0304,
        };
        let mut out = Vec::new();
        encode_packet(&punch, &mut out);
        assert_eq!(out[2], 0x02);
        assert_eq!(out.len(), HEADER_LEN + 29);
        assert_eq!(parse_packet(&out).unwrap(), punch);

        let open = Packet::RelayOpenReq {
            source_id: 1,
            target_id: 2,
            conv_id: 3,
            session_id: 0x5566_7788,
        };
        encode_packet(&open, &mut out);
        assert_eq!(out.len(), HEADER_LEN + 16);
        assert_eq!(parse_packet(&out).unwrap(), open);

        let ack = Packet::RelayOpenAck {
            peer_id: 2,
            conv_id: 3,
            session_id: 0x5566_7788,
            status: 0,
        };
        encode_packet(&ack, &mut out);
        assert_eq!(out.len(), HEADER_LEN + 13);
        assert_eq!(parse_packet(&out).unwrap(), ack);

        let data = Packet::RelayKcpData {
            source_id: 1,
            target_id: 2,
            session_id: 0x5566_7788,
            kcp_frame: &[1, 2, 3, 4],
        };
        encode_packet(&data, &mut out);
        assert_eq!(out.len(), HEADER_LEN + 12 + 4);
        assert_eq!(parse_packet(&out).unwrap(), data);

        let disc = Packet::DisconnectNotify {
            source_id: 1,
            target_id: 2,
            session_id: 0x5566_7788,
        };
        encode_packet(&disc, &mut out);
        assert_eq!(out.len(), HEADER_LEN + 12);
        assert_eq!(parse_packet(&out).unwrap(), disc);
    }

    #[test]
    fn test_v1_legacy_layouts_parse_with_zero_session() {
        let mut out = Vec::new();
        let punch = Packet::PunchInit {
            peer_id: 7,
            peer_public: pub_addr(),
            peer_lan: lan_addr(),
            conv_id: 9,
            session_id: 0,
            role: PunchRole::Client,
            attempt_id: 0,
        };
        encode_packet_version(&punch, LEGACY_PROTOCOL_VERSION, &mut out);
        assert_eq!(out[2], 0x01);
        assert_eq!(out.len(), HEADER_LEN + 21);
        assert_eq!(out[HEADER_LEN + 20], 2); // role Client at payload[20]
        let (parsed, version) = parse_packet_versioned(&out).unwrap();
        assert_eq!(version, 0x01);
        assert_eq!(parsed, punch);

        let data = Packet::RelayKcpData {
            source_id: 1,
            target_id: 2,
            session_id: 0,
            kcp_frame: &[9, 8, 7],
        };
        encode_packet_version(&data, LEGACY_PROTOCOL_VERSION, &mut out);
        assert_eq!(out.len(), HEADER_LEN + 8 + 3);
        assert_eq!(parse_packet(&out).unwrap(), data);
    }

    #[test]
    fn test_update_required_error_roundtrip() {
        let err = Packet::ConnectErr {
            target_id: 42,
            err_code: ConnectErrCode::UpdateRequired,
            attempt_id: 0,
        };
        let mut out = Vec::new();
        encode_packet_version(&err, LEGACY_PROTOCOL_VERSION, &mut out);
        assert_eq!(out[2], 0x01);
        assert_eq!(out.len(), HEADER_LEN + 5);
        assert_eq!(parse_packet(&out).unwrap(), err);
    }

    #[test]
    fn test_connect_err_v2_roundtrip_with_attempt() {
        let err = Packet::ConnectErr {
            target_id: 42,
            err_code: ConnectErrCode::InvalidPassword,
            attempt_id: 7,
        };
        let mut out = Vec::new();
        encode_packet(&err, &mut out);
        assert_eq!(out[2], 0x02);
        assert_eq!(out.len(), HEADER_LEN + 9);
        assert_eq!(parse_packet(&out).unwrap(), err);
    }

    #[test]
    fn test_rejects_unknown_version_and_short_payloads() {
        let mut out = vec![MAGIC[0], MAGIC[1], 0x03, 0x12];
        assert_eq!(
            parse_packet(&out),
            Err(ProtocolError::UnsupportedVersion(0x03))
        );
        out = vec![MAGIC[0], MAGIC[1], 0x02, 0x10, 0, 0, 0];
        assert_eq!(parse_packet(&out), Err(ProtocolError::InvalidPayload));
    }
    #[test]
    fn test_v2_binary_vectors_shared_with_clients() {
        // ConnectErr v2 Busy: "RV" 02 07 + target BE + 06 + attempt BE(7).
        let err = Packet::ConnectErr {
            target_id: 0x1122_3344,
            err_code: ConnectErrCode::Busy,
            attempt_id: 7,
        };
        let mut out = Vec::new();
        encode_packet(&err, &mut out);
        assert_eq!(
            out,
            vec![0x52, 0x56, 0x02, 0x07, 0x11, 0x22, 0x33, 0x44, 0x06, 0x00, 0x00, 0x00, 0x07]
        );
        assert_eq!(parse_packet(&out).unwrap(), err);

        // DisconnectNotify v2: source, target, session_id (tutti BE).
        let disc = Packet::DisconnectNotify {
            source_id: 0x1122_3344,
            target_id: 0x5566_7788,
            session_id: 5,
        };
        out.clear();
        encode_packet(&disc, &mut out);
        assert_eq!(
            out,
            vec![
                0x52, 0x56, 0x02, 0x11, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88, 0x00, 0x00,
                0x00, 0x05
            ]
        );
        assert_eq!(parse_packet(&out).unwrap(), disc);

        // RelayKcpData v2: sovraccarico 16 byte (header 4 + id 12) prima di KCP.
        let data = Packet::RelayKcpData {
            source_id: 1,
            target_id: 2,
            session_id: 3,
            kcp_frame: &[0xAA],
        };
        out.clear();
        encode_packet(&data, &mut out);
        assert_eq!(
            out,
            vec![0x52, 0x56, 0x02, 0x10, 0, 0, 0, 1, 0, 0, 0, 2, 0, 0, 0, 3, 0xAA]
        );
        assert_eq!(parse_packet(&out).unwrap(), data);
    }
}
