use crate::attr;
use crate::model::{Action, Facts};
use crate::state::Shared;
use anyhow::{Context, Result};
use std::collections::HashMap;
use std::net::{IpAddr, Ipv4Addr, Ipv6Addr, SocketAddr};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpStream, UdpSocket};

const V4_BASE: u32 = (198 << 24) | (18 << 16);
const V4_LAST: u32 = V4_BASE | 0x0001_ffff;
const V4_FIRST: u32 = V4_BASE + 0x0000_0201;
const V6_HEAD: [u8; 4] = [0xfd, 0x00, 0x00, 0x64];
const FAKE_TTL: u32 = 5;
const LISTEN_ADDR: &str = "127.0.0.1:53";

pub fn is_fake_addr(addr: &IpAddr) -> bool {
    match addr {
        IpAddr::V4(v4) => (u32::from(*v4) & 0xfffe_0000) == V4_BASE,
        IpAddr::V6(v6) => v6.octets()[..4] == V6_HEAD,
    }
}

pub struct FakeMap {
    by_name: HashMap<String, (Ipv4Addr, Ipv6Addr)>,
    by_addr: HashMap<IpAddr, String>,
    next_v4: u32,
    next_v6: u32,
}

impl FakeMap {
    pub fn new() -> Self {
        Self {
            by_name: HashMap::new(),
            by_addr: HashMap::new(),
            next_v4: V4_FIRST,
            next_v6: 0x100,
        }
    }

    pub fn allocate(&mut self, name: &str) -> (Ipv4Addr, Ipv6Addr) {
        let key = name.trim_end_matches('.').to_ascii_lowercase();
        if let Some(pair) = self.by_name.get(&key) {
            return *pair;
        }
        if self.by_name.len() >= 8192 {
            self.by_name.clear();
            self.by_addr.clear();
        }
        if self.next_v4 > V4_LAST {
            self.next_v4 = V4_FIRST;
        }
        let v4 = Ipv4Addr::from(self.next_v4);
        self.next_v4 += 1;
        let mut octets = [0u8; 16];
        octets[..4].copy_from_slice(&V6_HEAD);
        octets[12..].copy_from_slice(&self.next_v6.to_be_bytes());
        self.next_v6 = self.next_v6.wrapping_add(1).max(0x100);
        let v6 = Ipv6Addr::from(octets);
        self.by_addr.insert(IpAddr::V4(v4), key.clone());
        self.by_addr.insert(IpAddr::V6(v6), key.clone());
        self.by_name.insert(key, (v4, v6));
        (v4, v6)
    }

    pub fn domain_of(&self, addr: &IpAddr) -> Option<String> {
        self.by_addr.get(addr).cloned()
    }
}

impl Default for FakeMap {
    fn default() -> Self {
        Self::new()
    }
}

pub struct Question {
    pub id: u16,
    pub name: String,
    pub qtype: u16,
    pub question_end: usize,
}

pub fn parse_question(payload: &[u8]) -> Option<Question> {
    if payload.len() < 12 || payload[2] & 0x80 != 0 {
        return None;
    }
    let qd = u16::from_be_bytes([payload[4], payload[5]]);
    if qd == 0 {
        return None;
    }
    let mut pos = 12usize;
    let mut labels: Vec<String> = Vec::new();
    loop {
        let len = *payload.get(pos)? as usize;
        if len == 0 {
            pos += 1;
            break;
        }
        if len & 0xc0 != 0 {
            return None;
        }
        pos += 1;
        let label = payload.get(pos..pos + len)?;
        labels.push(String::from_utf8_lossy(label).into_owned());
        pos += len;
    }
    if pos + 4 > payload.len() {
        return None;
    }
    let qtype = u16::from_be_bytes([payload[pos], payload[pos + 1]]);
    Some(Question {
        id: u16::from_be_bytes([payload[0], payload[1]]),
        name: labels.join("."),
        qtype,
        question_end: pos + 4,
    })
}

fn fake_reply(payload: &[u8], question: &Question, v4: Ipv4Addr, v6: Ipv6Addr) -> Vec<u8> {
    let addr = if question.qtype == 28 {
        IpAddr::V6(v6)
    } else {
        IpAddr::V4(v4)
    };
    build_reply(payload, question, Some(addr))
}

fn nodata_reply(payload: &[u8], question: &Question) -> Vec<u8> {
    build_reply(payload, question, None)
}

fn build_reply(payload: &[u8], question: &Question, addr: Option<IpAddr>) -> Vec<u8> {
    let end = question.question_end.min(payload.len());
    let mut out = Vec::with_capacity(end + 32);
    out.extend_from_slice(&payload[..end]);
    out[0..2].copy_from_slice(&question.id.to_be_bytes());
    out[2] = (payload[2] & 0x01) | 0x80;
    out[3] = 0x80;
    out[6..8].copy_from_slice(&(if addr.is_some() { 1u16 } else { 0 }).to_be_bytes());
    out[8..12].copy_from_slice(&[0, 0, 0, 0]);
    if let Some(addr) = addr {
        out.extend_from_slice(&[0xc0, 0x0c]);
        let (rtype, rdata): (u16, Vec<u8>) = match addr {
            IpAddr::V4(v4) => (1, v4.octets().to_vec()),
            IpAddr::V6(v6) => (28, v6.octets().to_vec()),
        };
        out.extend_from_slice(&rtype.to_be_bytes());
        out.extend_from_slice(&[0x00, 0x01]);
        out.extend_from_slice(&FAKE_TTL.to_be_bytes());
        out.extend_from_slice(&(rdata.len() as u16).to_be_bytes());
        out.extend_from_slice(&rdata);
    }
    out
}

fn servfail(payload: &[u8], question: &Question) -> Vec<u8> {
    let end = question.question_end.min(payload.len());
    let mut out = payload[..end].to_vec();
    out[2] = (payload[2] & 0x01) | 0x80;
    out[3] = 0x82;
    out[6..12].copy_from_slice(&[0, 0, 0, 0, 0, 0]);
    out
}

pub fn build_query(name: &str, qtype: u16, id: u16) -> Option<Vec<u8>> {
    let mut out = Vec::with_capacity(64);
    out.extend_from_slice(&id.to_be_bytes());
    out.extend_from_slice(&[0x01, 0x00]);
    out.extend_from_slice(&[0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);
    for label in name.trim_end_matches('.').split('.') {
        if label.is_empty() || label.len() > 63 {
            return None;
        }
        out.push(label.len() as u8);
        out.extend_from_slice(label.as_bytes());
    }
    out.push(0);
    out.extend_from_slice(&qtype.to_be_bytes());
    out.extend_from_slice(&[0x00, 0x01]);
    Some(out)
}

fn parse_answers(payload: &[u8]) -> Vec<IpAddr> {
    if payload.len() < 12 {
        return Vec::new();
    }
    let qd = u16::from_be_bytes([payload[4], payload[5]]) as usize;
    let an = u16::from_be_bytes([payload[6], payload[7]]) as usize;
    let mut pos = 12usize;
    for _ in 0..qd {
        let Some(advance) = skip_name(payload, pos) else {
            return Vec::new();
        };
        pos = advance;
        if pos + 4 > payload.len() {
            return Vec::new();
        }
        pos += 4;
    }
    let mut out = Vec::new();
    for _ in 0..an {
        let Some(next) = skip_name(payload, pos) else {
            break;
        };
        pos = next;
        if pos + 10 > payload.len() {
            break;
        }
        let rtype = u16::from_be_bytes([payload[pos], payload[pos + 1]]);
        let rdlen = u16::from_be_bytes([payload[pos + 8], payload[pos + 9]]) as usize;
        let start = pos + 10;
        let end = start + rdlen;
        if end > payload.len() {
            break;
        }
        let rd = &payload[start..end];
        match (rtype, rd.len()) {
            (1, 4) => out.push(IpAddr::V4(Ipv4Addr::new(rd[0], rd[1], rd[2], rd[3]))),
            (28, 16) => {
                let mut bytes = [0u8; 16];
                bytes.copy_from_slice(rd);
                out.push(IpAddr::V6(Ipv6Addr::from(bytes)));
            }
            _ => {}
        }
        pos = end;
    }
    out
}

fn skip_name(payload: &[u8], mut pos: usize) -> Option<usize> {
    loop {
        let len = *payload.get(pos)? as usize;
        if len == 0 {
            return Some(pos + 1);
        }
        if len & 0xc0 == 0xc0 {
            return Some(pos + 2);
        }
        if len & 0xc0 != 0 {
            return None;
        }
        pos += 1 + len;
        if pos > payload.len() {
            return None;
        }
    }
}

pub struct Resolver {
    upstreams: Vec<IpAddr>,
    cache: Mutex<HashMap<String, (IpAddr, Instant)>>,
}

impl Resolver {
    pub fn new(upstreams: Vec<IpAddr>) -> Self {
        Self {
            upstreams,
            cache: Mutex::new(HashMap::new()),
        }
    }

    pub fn upstreams(&self) -> &[IpAddr] {
        &self.upstreams
    }

    pub async fn resolve(&self, name: &str) -> Option<IpAddr> {
        let key = name.to_ascii_lowercase();
        if let Ok(cache) = self.cache.lock() {
            if let Some((ip, at)) = cache.get(&key) {
                if at.elapsed() < Duration::from_secs(120) {
                    return Some(*ip);
                }
            }
        }
        for qtype in [1u16, 28u16] {
            let query = build_query(name, qtype, random_id())?;
            if let Some(reply) = forward_udp(&query, &self.upstreams).await {
                if let Some(ip) = parse_answers(&reply).into_iter().next() {
                    if let Ok(mut cache) = self.cache.lock() {
                        if cache.len() > 2048 {
                            cache.clear();
                        }
                        cache.insert(key, (ip, Instant::now()));
                    }
                    return Some(ip);
                }
            }
        }
        None
    }

    pub async fn resolve_host(&self, host: &str) -> Option<IpAddr> {
        if let Ok(ip) = host.parse::<IpAddr>() {
            return Some(ip);
        }
        self.resolve(host).await
    }
}

fn random_id() -> u16 {
    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap_or_default();
    (now.subsec_nanos() as u16) ^ (std::process::id() as u16)
}

pub async fn forward_udp(query: &[u8], upstreams: &[IpAddr]) -> Option<Vec<u8>> {
    for upstream in upstreams {
        let bind = if upstream.is_ipv4() { "0.0.0.0:0" } else { "[::]:0" };
        let Ok(sock) = UdpSocket::bind(bind).await else {
            continue;
        };
        if sock.connect(SocketAddr::new(*upstream, 53)).await.is_err() {
            continue;
        }
        if sock.send(query).await.is_err() {
            continue;
        }
        let mut buf = vec![0u8; 4096];
        match tokio::time::timeout(Duration::from_millis(1500), sock.recv(&mut buf)).await {
            Ok(Ok(n)) if n >= 12 => {
                buf.truncate(n);
                return Some(buf);
            }
            _ => continue,
        }
    }
    None
}

async fn forward_tcp(query: &[u8], upstreams: &[IpAddr]) -> Option<Vec<u8>> {
    for upstream in upstreams {
        let addr = SocketAddr::new(*upstream, 53);
        let mut stream = match tokio::time::timeout(
            Duration::from_millis(1500),
            TcpStream::connect(addr),
        )
        .await
        {
            Ok(Ok(stream)) => stream,
            _ => continue,
        };
        let mut framed = Vec::with_capacity(query.len() + 2);
        framed.extend_from_slice(&(query.len() as u16).to_be_bytes());
        framed.extend_from_slice(query);
        if stream.write_all(&framed).await.is_err() {
            continue;
        }
        let mut len = [0u8; 2];
        if tokio::time::timeout(Duration::from_millis(1500), stream.read_exact(&mut len))
            .await
            .is_err()
        {
            continue;
        }
        let mut buf = vec![0u8; u16::from_be_bytes(len) as usize];
        if tokio::time::timeout(Duration::from_millis(1500), stream.read_exact(&mut buf))
            .await
            .is_err()
        {
            continue;
        }
        return Some(buf);
    }
    None
}

pub struct DnsServer {
    stop: Arc<AtomicBool>,
    tasks: Vec<tokio::task::JoinHandle<()>>,
}

impl DnsServer {
    pub async fn start(
        shared: Arc<Shared>,
        map: Arc<Mutex<FakeMap>>,
        resolver: Arc<Resolver>,
    ) -> Result<DnsServer> {
        let udp = Arc::new(
            UdpSocket::bind(LISTEN_ADDR)
                .await
                .with_context(|| format!("binding UDP {LISTEN_ADDR}"))?,
        );
        let tcp = TcpListener::bind(LISTEN_ADDR)
            .await
            .with_context(|| format!("binding TCP {LISTEN_ADDR}"))?;
        let stop = Arc::new(AtomicBool::new(false));
        let mut tasks = Vec::new();

        let stop_udp = stop.clone();
        let shared_udp = shared.clone();
        let map_udp = map.clone();
        let resolver_udp = resolver.clone();
        tasks.push(tokio::spawn(async move {
            let mut buf = vec![0u8; 4096];
            loop {
                if stop_udp.load(Ordering::SeqCst) {
                    break;
                }
                let recv = tokio::time::timeout(
                    Duration::from_millis(500),
                    udp.recv_from(&mut buf),
                )
                .await;
                let Ok(Ok((n, peer))) = recv else {
                    continue;
                };
                let packet = buf[..n].to_vec();
                let sock = udp.clone();
                let shared = shared_udp.clone();
                let map = map_udp.clone();
                let resolver = resolver_udp.clone();
                tokio::spawn(async move {
                    if let Some(reply) =
                        answer_query(&packet, peer, true, &shared, &map, &resolver).await
                    {
                        let _ = sock.send_to(&reply, peer).await;
                    }
                });
            }
        }));

        let stop_tcp = stop.clone();
        let shared_tcp = shared.clone();
        let map_tcp = map.clone();
        let resolver_tcp = resolver.clone();
        tasks.push(tokio::spawn(async move {
            loop {
                if stop_tcp.load(Ordering::SeqCst) {
                    break;
                }
                let accept = tokio::time::timeout(
                    Duration::from_millis(500),
                    tcp.accept(),
                )
                .await;
                let Ok(Ok((mut stream, peer))) = accept else {
                    continue;
                };
                let shared = shared_tcp.clone();
                let map = map_tcp.clone();
                let resolver = resolver_tcp.clone();
                tokio::spawn(async move {
                    let mut len = [0u8; 2];
                    if stream.read_exact(&mut len).await.is_err() {
                        return;
                    }
                    let mut packet = vec![0u8; u16::from_be_bytes(len) as usize];
                    if stream.read_exact(&mut packet).await.is_err() {
                        return;
                    }
                    if let Some(reply) =
                        answer_query(&packet, peer, false, &shared, &map, &resolver).await
                    {
                        let mut framed = Vec::with_capacity(reply.len() + 2);
                        framed.extend_from_slice(&(reply.len() as u16).to_be_bytes());
                        framed.extend_from_slice(&reply);
                        let _ = stream.write_all(&framed).await;
                    }
                });
            }
        }));

        Ok(DnsServer { stop, tasks })
    }

    pub async fn stop(self) {
        self.stop.store(true, Ordering::SeqCst);
        for task in self.tasks {
            let _ = tokio::time::timeout(Duration::from_secs(2), task).await;
        }
    }
}

async fn answer_query(
    packet: &[u8],
    peer: SocketAddr,
    udp: bool,
    shared: &Arc<Shared>,
    map: &Arc<Mutex<FakeMap>>,
    resolver: &Arc<Resolver>,
) -> Option<Vec<u8>> {
    let question = parse_question(packet)?;
    if question.name.is_empty() {
        return None;
    }
    if shared
        .config()
        .proxies
        .iter()
        .any(|proxy| crate::model::ProxySpec::parse(&proxy.url)
            .map(|spec| spec.host.eq_ignore_ascii_case(&question.name))
            .unwrap_or(false))
    {
        return Some(
            if udp {
                forward_udp(packet, resolver.upstreams()).await
            } else {
                forward_tcp(packet, resolver.upstreams()).await
            }
            .unwrap_or_else(|| servfail(packet, &question)),
        );
    }
    let owner = if udp {
        attr::lookup_udp(peer.port())
    } else {
        attr::lookup_tcp(peer.port())
    };
    let excluded = owner
        .as_ref()
        .map(|o| shared.is_excluded(o.pid))
        .unwrap_or(false);
    let capture = if excluded {
        false
    } else {
        let facts = Facts {
            bundle_id: owner.as_ref().and_then(|o| o.bundle_id.clone()),
            app_name: owner.as_ref().and_then(|o| o.name.clone()),
            app_path: owner.as_ref().map(|o| o.path.clone()),
            domain: Some(question.name.clone()),
            port: 0,
        };
        let matched = shared.config().match_dns(&facts);
        !matches!(matched.action, Action::Direct)
    };

    if capture {
        if question.qtype == 1 || question.qtype == 28 {
            let pair = {
                let mut map = map.lock().ok()?;
                map.allocate(&question.name)
            };
            shared.log(
                "debug",
                format!(
                    "dns capture {} for {peer} (app {})",
                    question.name,
                    owner
                        .as_ref()
                        .and_then(|o| o.name.clone())
                        .unwrap_or_else(|| "unknown".into())
                ),
            );
            return Some(fake_reply(packet, &question, pair.0, pair.1));
        }
        if question.qtype == 64 || question.qtype == 65 {
            return Some(nodata_reply(packet, &question));
        }
    }

    let reply = if udp {
        forward_udp(packet, resolver.upstreams()).await
    } else {
        forward_tcp(packet, resolver.upstreams()).await
    };
    Some(reply.unwrap_or_else(|| servfail(packet, &question)))
}
