use std::net::{Ipv4Addr, SocketAddrV4};

pub const MAGIC: [u8; 2] = [0x52, 0x56]; // "RV"
pub const PROTOCOL_VERSION: u8 = 0x01;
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
    /// 0x02: [assigned_id:4][pub_ip:4][pub_port:2][status:1] (11 bytes payload)
    RegisterAck {
        assigned_id: u32,
        public_addr: SocketAddrV4,
        status: u8,
    },
    /// 0x03: [device_id:4][timestamp_ms:8] (12 bytes payload)
    HeartbeatPing {
        device_id: u32,
        timestamp_ms: u64,
    },
    /// 0x04: [timestamp_ms:8][online_peers:4] (12 bytes payload)
    HeartbeatPong {
        timestamp_ms: u64,
        online_peers: u32,
    },
    /// 0x05: [source_id:4][target_id:4][token:16][pass_hash:32] (56 bytes payload)
    ConnectReq {
        source_id: u32,
        target_id: u32,
        token: [u8; 16],
        pass_hash: [u8; 32],
    },
    /// 0x06: [peer_id:4][peer_pub_ip:4][peer_pub_port:2][peer_lan_ip:4][peer_lan_port:2][conv_id:4][role:1] (21 bytes payload)
    PunchInit {
        peer_id: u32,
        peer_public: SocketAddrV4,
        peer_lan: SocketAddrV4,
        conv_id: u32,
        role: PunchRole,
    },
    /// 0x07: [target_id:4][err_code:1] (5 bytes payload)
    ConnectErr {
        target_id: u32,
        err_code: ConnectErrCode,
    },
    /// 0x08: [source_id:4][target_id:4][conv_id:4] (12 bytes payload)
    RelayOpenReq {
        source_id: u32,
        target_id: u32,
        conv_id: u32,
    },
    /// 0x09: [peer_id:4][conv_id:4][status:1] (9 bytes payload)
    RelayOpenAck {
        peer_id: u32,
        conv_id: u32,
        status: u8,
    },
    /// 0x10: [source_id:4][target_id:4][kcp_frame...] (8+ bytes payload)
    RelayKcpData {
        source_id: u32,
        target_id: u32,
        kcp_frame: &'a [u8],
    },
    /// 0x11: [source_id:4][target_id:4] (8 bytes payload)
    DisconnectNotify {
        source_id: u32,
        target_id: u32,
    },
    /// 0x12: LAN discovery request (empty payload)
    DiscoverReq,
    /// 0x13: [server_port:2] (2 bytes payload)
    DiscoverAck {
        server_port: u16,
    },
}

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

pub fn parse_packet(buf: &[u8]) -> Result<Packet<'_>, ProtocolError> {
    if buf.len() < HEADER_LEN {
        return Err(ProtocolError::TooShort);
    }
    if buf[0..2] != MAGIC {
        return Err(ProtocolError::BadMagic);
    }
    let version = buf[2];
    if version != PROTOCOL_VERSION {
        return Err(ProtocolError::UnsupportedVersion(version));
    }
    let opcode = buf[3];
    let payload = &buf[HEADER_LEN..];

    match opcode {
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
            Ok(Packet::RegisterReq {
                token,
                device_type,
                lan_addr,
                pass_hash,
            })
        }
        0x02 => {
            if payload.len() < 11 {
                return Err(ProtocolError::InvalidPayload);
            }
            let assigned_id = read_u32(payload, 0);
            let public_addr = read_sockv4(payload, 4);
            let status = payload[10];
            Ok(Packet::RegisterAck {
                assigned_id,
                public_addr,
                status,
            })
        }
        0x03 => {
            if payload.len() < 12 {
                return Err(ProtocolError::InvalidPayload);
            }
            Ok(Packet::HeartbeatPing {
                device_id: read_u32(payload, 0),
                timestamp_ms: read_u64(payload, 4),
            })
        }
        0x04 => {
            if payload.len() < 12 {
                return Err(ProtocolError::InvalidPayload);
            }
            Ok(Packet::HeartbeatPong {
                timestamp_ms: read_u64(payload, 0),
                online_peers: read_u32(payload, 8),
            })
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
            Ok(Packet::ConnectReq {
                source_id,
                target_id,
                token,
                pass_hash,
            })
        }
        0x06 => {
            if payload.len() < 21 {
                return Err(ProtocolError::InvalidPayload);
            }
            let peer_id = read_u32(payload, 0);
            let peer_public = read_sockv4(payload, 4);
            let peer_lan = read_sockv4(payload, 10);
            let conv_id = read_u32(payload, 16);
            let role = match payload[20] {
                1 => PunchRole::Host,
                2 => PunchRole::Client,
                _ => return Err(ProtocolError::InvalidPayload),
            };
            Ok(Packet::PunchInit {
                peer_id,
                peer_public,
                peer_lan,
                conv_id,
                role,
            })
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
                _ => return Err(ProtocolError::InvalidPayload),
            };
            Ok(Packet::ConnectErr {
                target_id,
                err_code,
            })
        }
        0x08 => {
            if payload.len() < 12 {
                return Err(ProtocolError::InvalidPayload);
            }
            Ok(Packet::RelayOpenReq {
                source_id: read_u32(payload, 0),
                target_id: read_u32(payload, 4),
                conv_id: read_u32(payload, 8),
            })
        }
        0x09 => {
            if payload.len() < 9 {
                return Err(ProtocolError::InvalidPayload);
            }
            Ok(Packet::RelayOpenAck {
                peer_id: read_u32(payload, 0),
                conv_id: read_u32(payload, 4),
                status: payload[8],
            })
        }
        0x10 => {
            if payload.len() < 9 {
                return Err(ProtocolError::InvalidPayload);
            }
            Ok(Packet::RelayKcpData {
                source_id: read_u32(payload, 0),
                target_id: read_u32(payload, 4),
                kcp_frame: &payload[8..],
            })
        }
        0x11 => {
            if payload.len() < 8 {
                return Err(ProtocolError::InvalidPayload);
            }
            Ok(Packet::DisconnectNotify {
                source_id: read_u32(payload, 0),
                target_id: read_u32(payload, 4),
            })
        }
        0x12 => Ok(Packet::DiscoverReq),
        0x13 => {
            if payload.len() < 2 {
                return Err(ProtocolError::InvalidPayload);
            }
            Ok(Packet::DiscoverAck {
                server_port: read_u16(payload, 0),
            })
        }
        other => Err(ProtocolError::UnknownOpcode(other)),
    }
}

fn write_sockv4(out: &mut Vec<u8>, addr: SocketAddrV4) {
    out.extend_from_slice(&addr.ip().octets());
    out.extend_from_slice(&addr.port().to_be_bytes());
}

pub fn encode_packet(pkt: &Packet<'_>, out: &mut Vec<u8>) {
    out.clear();
    out.extend_from_slice(&MAGIC);
    out.push(PROTOCOL_VERSION);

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
        } => {
            out.push(0x02);
            out.extend_from_slice(&assigned_id.to_be_bytes());
            write_sockv4(out, *public_addr);
            out.push(*status);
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
        } => {
            out.push(0x05);
            out.extend_from_slice(&source_id.to_be_bytes());
            out.extend_from_slice(&target_id.to_be_bytes());
            out.extend_from_slice(token);
            out.extend_from_slice(pass_hash);
        }
        Packet::PunchInit {
            peer_id,
            peer_public,
            peer_lan,
            conv_id,
            role,
        } => {
            out.push(0x06);
            out.extend_from_slice(&peer_id.to_be_bytes());
            write_sockv4(out, *peer_public);
            write_sockv4(out, *peer_lan);
            out.extend_from_slice(&conv_id.to_be_bytes());
            out.push(*role as u8);
        }
        Packet::ConnectErr {
            target_id,
            err_code,
        } => {
            out.push(0x07);
            out.extend_from_slice(&target_id.to_be_bytes());
            out.push(*err_code as u8);
        }
        Packet::RelayOpenReq {
            source_id,
            target_id,
            conv_id,
        } => {
            out.push(0x08);
            out.extend_from_slice(&source_id.to_be_bytes());
            out.extend_from_slice(&target_id.to_be_bytes());
            out.extend_from_slice(&conv_id.to_be_bytes());
        }
        Packet::RelayOpenAck {
            peer_id,
            conv_id,
            status,
        } => {
            out.push(0x09);
            out.extend_from_slice(&peer_id.to_be_bytes());
            out.extend_from_slice(&conv_id.to_be_bytes());
            out.push(*status);
        }
        Packet::RelayKcpData {
            source_id,
            target_id,
            kcp_frame,
        } => {
            out.push(0x10);
            out.extend_from_slice(&source_id.to_be_bytes());
            out.extend_from_slice(&target_id.to_be_bytes());
            out.extend_from_slice(kcp_frame);
        }
        Packet::DisconnectNotify {
            source_id,
            target_id,
        } => {
            out.push(0x11);
            out.extend_from_slice(&source_id.to_be_bytes());
            out.extend_from_slice(&target_id.to_be_bytes());
        }
        Packet::DiscoverReq => {
            out.push(0x12);
        }
        Packet::DiscoverAck { server_port } => {
            out.push(0x13);
            out.extend_from_slice(&server_port.to_be_bytes());
        }
    }
}
