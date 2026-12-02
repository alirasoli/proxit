use crate::attr;
use crate::dns::{is_fake_addr, FakeMap, Resolver};
use crate::model::{Action, Facts, FlowRecord, Matched, ProxySpec};
use crate::socks5;
use crate::state::Shared;
use crate::tun::Tun;
use anyhow::Result;
use smoltcp::iface::{Config, Interface, SocketHandle, SocketSet};
use smoltcp::phy::{ChecksumCapabilities, Device, DeviceCapabilities, Medium, RxToken, TxToken};
use smoltcp::socket::tcp;
use smoltcp::time::Instant as SmolInstant;
use smoltcp::wire::{HardwareAddress, IpAddress, IpCidr, IpEndpoint, IpListenEndpoint, Ipv4Address, Ipv6Address};
use std::collections::{HashMap, VecDeque};
use std::net::{IpAddr, SocketAddr};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpStream;
use tokio::sync::mpsc;

const MTU: usize = 1500;
const TCP_BUFFER: usize = 256 * 1024;
const MAX_FLOWS: usize = 512;
const MAX_PENDING: usize = 8 * 1024 * 1024;
const IDLE_TIMEOUT: Duration = Duration::from_secs(180);

pub enum UpMsg {
    Data(Vec<u8>),
    Shutdown,
}

enum DownMsg {
    Data(Vec<u8>),
    Eof,
    Error(String),
}

enum Cmd {
    Down { id: u64, msg: DownMsg },
    UpReady { id: u64, tx: mpsc::Sender<UpMsg> },
    StartError { id: u64, error: String },
}

pub struct StackHandle {
    stop: Arc<AtomicBool>,
    task: tokio::task::JoinHandle<()>,
}

impl StackHandle {
    pub async fn stop(self) {
        self.stop.store(true, Ordering::SeqCst);
        let _ = tokio::time::timeout(Duration::from_secs(3), self.task).await;
    }
}

struct TunDevice {
    tun: Tun,
    queue: VecDeque<Vec<u8>>,
    syns: Vec<(SocketAddr, SocketAddr)>,
}

impl TunDevice {
    fn new(tun: Tun) -> Self {
        Self {
            tun,
            queue: VecDeque::new(),
            syns: Vec::new(),
        }
    }

    fn pump(&mut self) {
        let mut buf = vec![0u8; MTU + 128];
        for _ in 0..512 {
            match self.tun.read_packet(&mut buf) {
                Ok(Some(len)) => {
                    let packet = buf[..len].to_vec();
                    if let Some(info) = inspect(&packet) {
                        if info.is_syn {
                            self.syns.push((info.src, info.dst));
                        }
                    }
                    self.queue.push_back(packet);
                }
                Ok(None) | Err(_) => break,
            }
        }
    }
}

struct PacketInfo {
    src: SocketAddr,
    dst: SocketAddr,
    is_syn: bool,
}

fn inspect(packet: &[u8]) -> Option<PacketInfo> {
    if packet.is_empty() {
        return None;
    }
    match packet[0] >> 4 {
        4 if packet.len() >= 28 => {
            let header = ((packet[0] & 0x0f) as usize) * 4;
            let proto = packet[9];
            if (proto != 6 && proto != 17) || packet.len() < header + 8 {
                return None;
            }
            let src = IpAddr::from([packet[12], packet[13], packet[14], packet[15]]);
            let dst = IpAddr::from([packet[16], packet[17], packet[18], packet[19]]);
            let sport = u16::from_be_bytes([packet[header], packet[header + 1]]);
            let dport = u16::from_be_bytes([packet[header + 2], packet[header + 3]]);
            let is_syn = proto == 6
                && packet.len() >= header + 14
                && packet[header + 13] & 0x02 != 0
                && packet[header + 13] & 0x10 == 0;
            Some(PacketInfo {
                src: SocketAddr::new(src, sport),
                dst: SocketAddr::new(dst, dport),
                is_syn,
            })
        }
        6 if packet.len() >= 48 => {
            let proto = packet[6];
            if proto != 6 && proto != 17 {
                return None;
            }
            let mut src_bytes = [0u8; 16];
            src_bytes.copy_from_slice(&packet[8..24]);
            let mut dst_bytes = [0u8; 16];
            dst_bytes.copy_from_slice(&packet[24..40]);
            let sport = u16::from_be_bytes([packet[40], packet[41]]);
            let dport = u16::from_be_bytes([packet[42], packet[43]]);
            let is_syn = proto == 6
                && packet.len() >= 54
                && packet[53] & 0x02 != 0
                && packet[53] & 0x10 == 0;
            Some(PacketInfo {
                src: SocketAddr::new(IpAddr::from(src_bytes), sport),
                dst: SocketAddr::new(IpAddr::from(dst_bytes), dport),
                is_syn,
            })
        }
        _ => None,
    }
}

struct TunRx(Vec<u8>);

impl RxToken for TunRx {
    fn consume<R, F>(self, f: F) -> R
    where
        F: FnOnce(&[u8]) -> R,
    {
        f(&self.0)
    }
}

struct TunTx<'a>(&'a Tun);

impl TxToken for TunTx<'_> {
    fn consume<R, F>(self, len: usize, f: F) -> R
    where
        F: FnOnce(&mut [u8]) -> R,
    {
        let mut buf = vec![0u8; len];
        let result = f(&mut buf);
        if let Err(e) = self.0.write_packet(&buf) {
            eprintln!("tun write failed: {e}");
        }
        result
    }
}

impl Device for TunDevice {
    type RxToken<'a> = TunRx;
    type TxToken<'a> = TunTx<'a>;

    fn receive(&mut self, _timestamp: SmolInstant) -> Option<(TunRx, TunTx<'_>)> {
        let packet = self.queue.pop_front()?;
        Some((TunRx(packet), TunTx(&self.tun)))
    }

    fn transmit(&mut self, _timestamp: SmolInstant) -> Option<TunTx<'_>> {
        Some(TunTx(&self.tun))
    }

    fn capabilities(&self) -> DeviceCapabilities {
        let mut caps = DeviceCapabilities::default();
        caps.medium = Medium::Ip;
        caps.max_transmission_unit = MTU;
        caps.checksum = ChecksumCapabilities::default();
        caps
    }
}

struct Flow {
    id: u64,
    handle: SocketHandle,
    src: SocketAddr,
    dst: SocketAddr,
    created: Instant,
    last_activity: Instant,
    starting: bool,
    aborted: bool,
    closing: bool,
    app_closed: bool,
    down_eof: bool,
    up_tx: Option<mpsc::Sender<UpMsg>>,
    pending: VecDeque<Vec<u8>>,
    pending_bytes: usize,
    bytes_up: u64,
    bytes_down: u64,
    error: Option<String>,
}

pub fn spawn(
    tun: Tun,
    shared: Arc<Shared>,
    map: Arc<Mutex<FakeMap>>,
    resolver: Arc<Resolver>,
) -> StackHandle {
    let stop = Arc::new(AtomicBool::new(false));
    let stop_flag = stop.clone();
    let task = tokio::spawn(async move {
        if let Err(e) = run(tun, shared, map, resolver, stop_flag).await {
            eprintln!("stack stopped: {e:#}");
        }
    });
    StackHandle { stop, task }
}

async fn run(
    tun: Tun,
    shared: Arc<Shared>,
    map: Arc<Mutex<FakeMap>>,
    resolver: Arc<Resolver>,
    stop: Arc<AtomicBool>,
) -> Result<()> {
    let mut device = TunDevice::new(tun);
    let start = Instant::now();
    let mut config = Config::new(HardwareAddress::Ip);
    config.random_seed = seed();
    let mut iface = Interface::new(config, &mut device, SmolInstant::from_millis(0));
    iface.set_any_ip(true);
    iface.update_ip_addrs(|addrs| {
        let _ = addrs.push(IpCidr::new(IpAddress::v4(198, 18, 0, 2), 32));
        let _ = addrs.push(IpCidr::new(
            IpAddress::v6(0xfd00, 0x0064, 0, 0, 0, 0, 0, 2),
            128,
        ));
    });
    let _ = iface
        .routes_mut()
        .add_default_ipv4_route(Ipv4Address::new(198, 18, 0, 2));
    let _ = iface.routes_mut().add_default_ipv6_route(Ipv6Address::new(
        0xfd00, 0x0064, 0, 0, 0, 0, 0, 2,
    ));

    let mut sockets = SocketSet::new(Vec::new());
    let mut listeners: Vec<SocketHandle> = Vec::new();
    let mut flows: HashMap<u64, Flow> = HashMap::new();
    let mut flow_of: HashMap<SocketHandle, u64> = HashMap::new();
    let (cmd_tx, mut cmd_rx) = mpsc::unbounded_channel::<Cmd>();

    while !stop.load(Ordering::SeqCst) {
        while let Ok(cmd) = cmd_rx.try_recv() {
            apply_cmd(cmd, &mut flows);
        }

        device.pump();
        for (_src, dst) in std::mem::take(&mut device.syns) {
            if flows.len() >= MAX_FLOWS {
                shared.log("warn", "flow limit reached; dropping new connections");
                break;
            }
            ensure_listener(&mut sockets, &mut listeners, &flow_of, dst);
        }

        let now = SmolInstant::from_millis(start.elapsed().as_millis() as i64);
        iface.poll(now, &mut device, &mut sockets);

        for handle in listeners.clone() {
            if flow_of.contains_key(&handle) {
                continue;
            }
            let socket = sockets.get::<tcp::Socket>(handle);
            let state = socket.state();
            if state == tcp::State::Listen || state == tcp::State::Closed {
                continue;
            }
            let (Some(remote), Some(local)) = (socket.remote_endpoint(), socket.local_endpoint())
            else {
                continue;
            };
            let id = shared.next_id.fetch_add(1, Ordering::SeqCst);
            flow_of.insert(handle, id);
            flows.insert(
                id,
                Flow {
                    id,
                    handle,
                    src: socket_addr(remote),
                    dst: socket_addr(local),
                    created: Instant::now(),
                    last_activity: Instant::now(),
                    starting: false,
                    aborted: false,
                    closing: false,
                    app_closed: false,
                    down_eof: false,
                    up_tx: None,
                    pending: VecDeque::new(),
                    pending_bytes: 0,
                    bytes_up: 0,
                    bytes_down: 0,
                    error: None,
                },
            );
        }

        for id in flows.keys().copied().collect::<Vec<u64>>() {
            let Some(flow) = flows.get_mut(&id) else {
                continue;
            };
            if !flow.starting && !flow.aborted && flow.up_tx.is_none() {
                flow.starting = true;
                spawn_start(flow, &shared, &map, &resolver, &cmd_tx);
            }
            pump_flow(flow, &mut sockets);
            if flow.last_activity.elapsed() > IDLE_TIMEOUT {
                flow.error.get_or_insert_with(|| "idle timeout".into());
                flow.aborted = true;
            }
            if flow.aborted {
                sockets.get_mut::<tcp::Socket>(flow.handle).abort();
            }
        }

        let mut dead: Vec<SocketHandle> = Vec::new();
        for handle in &listeners {
            let state = sockets.get::<tcp::Socket>(*handle).state();
            if state == tcp::State::Closed || state == tcp::State::TimeWait {
                dead.push(*handle);
            }
        }
        for handle in dead {
            if let Some(id) = flow_of.remove(&handle) {
                if let Some(flow) = flows.remove(&id) {
                    finish_flow(&shared, flow);
                }
            }
            sockets.remove(handle);
            listeners.retain(|h| *h != handle);
        }

        tokio::time::sleep(Duration::from_millis(2)).await;
    }

    for (_, flow) in flows.drain() {
        finish_flow(&shared, flow);
    }
    Ok(())
}

fn ensure_listener(
    sockets: &mut SocketSet<'_>,
    listeners: &mut Vec<SocketHandle>,
    flow_of: &HashMap<SocketHandle, u64>,
    dst: SocketAddr,
) {
    let endpoint = IpListenEndpoint {
        addr: Some(ip_address(dst.ip())),
        port: dst.port(),
    };
    let exists = listeners.iter().any(|handle| {
        let socket = sockets.get::<tcp::Socket>(*handle);
        let state = socket.state();
        if socket.listen_endpoint() != endpoint {
            return false;
        }
        state == tcp::State::SynReceived || (state == tcp::State::Listen && !flow_of.contains_key(handle))
    });
    if exists {
        return;
    }
    let mut socket = tcp::Socket::new(
        tcp::SocketBuffer::new(vec![0u8; TCP_BUFFER]),
        tcp::SocketBuffer::new(vec![0u8; TCP_BUFFER]),
    );
    socket.set_nagle_enabled(false);
    if socket.listen(endpoint).is_ok() {
        listeners.push(sockets.add(socket));
    }
}

fn apply_cmd(cmd: Cmd, flows: &mut HashMap<u64, Flow>) {
    match cmd {
        Cmd::Down { id, msg } => {
            let Some(flow) = flows.get_mut(&id) else {
                return;
            };
            match msg {
                DownMsg::Data(data) => {
                    if flow.pending_bytes + data.len() > MAX_PENDING {
                        flow.error.get_or_insert_with(|| "download buffer overflow".into());
                        flow.aborted = true;
                        return;
                    }
                    flow.pending_bytes += data.len();
                    flow.pending.push_back(data);
                }
                DownMsg::Eof => flow.down_eof = true,
                DownMsg::Error(error) => {
                    flow.error.get_or_insert(error);
                    flow.down_eof = true;
                }
            }
        }
        Cmd::UpReady { id, tx } => {
            if let Some(flow) = flows.get_mut(&id) {
                flow.up_tx = Some(tx);
                flow.last_activity = Instant::now();
            }
        }
        Cmd::StartError { id, error } => {
            if let Some(flow) = flows.get_mut(&id) {
                flow.error.get_or_insert(error);
                flow.aborted = true;
            }
        }
    }
}

fn spawn_start(
    flow: &Flow,
    shared: &Arc<Shared>,
    map: &Arc<Mutex<FakeMap>>,
    resolver: &Arc<Resolver>,
    cmd_tx: &mpsc::UnboundedSender<Cmd>,
) {
    let id = flow.id;
    let src = flow.src;
    let dst = flow.dst;
    let shared = shared.clone();
    let map = map.clone();
    let resolver = resolver.clone();
    let cmd = cmd_tx.clone();
    tokio::spawn(async move {
        let owner = tokio::task::spawn_blocking(move || attr::lookup_tcp(src.port()))
            .await
            .ok()
            .flatten();
        if owner
            .as_ref()
            .map(|o| shared.is_excluded(o.pid))
            .unwrap_or(false)
        {
            let _ = cmd.send(Cmd::StartError {
                id,
                error: "excluded process".into(),
            });
            return;
        }
        let domain = map.lock().ok().and_then(|m| m.domain_of(&dst.ip()));
        let facts = Facts {
            bundle_id: owner.as_ref().and_then(|o| o.bundle_id.clone()),
            app_name: owner.as_ref().and_then(|o| o.name.clone()),
            app_path: owner.as_ref().map(|o| o.path.clone()),
            domain: domain.clone(),
            port: dst.port(),
        };
        let config = shared.config();
        let matched = if shared.force_direct() {
            Matched {
                rule: None,
                action: Action::Direct,
            }
        } else {
            config.match_flow(&facts)
        };
        let record = FlowRecord {
            id,
            ts_ms: crate::model::now_ms(),
            app: owner
                .as_ref()
                .and_then(|o| o.name.clone())
                .or_else(|| owner.as_ref().and_then(|o| attr::file_name(&o.path))),
            bundle_id: owner.as_ref().and_then(|o| o.bundle_id.clone()),
            domain: domain.clone(),
            target: domain.clone().unwrap_or_else(|| dst.ip().to_string()),
            port: dst.port(),
            proto: "tcp".into(),
            rule: matched.rule.clone(),
            action: matched.action.as_str().to_string(),
            confidence: if owner.is_some() {
                "exact".into()
            } else {
                "unknown".into()
            },
            bytes_up: 0,
            bytes_down: 0,
            duration_ms: 0,
            error: None,
        };
        shared.begin_flow(record);

        if matches!(matched.action, Action::Block) {
            let _ = cmd.send(Cmd::StartError {
                id,
                error: "blocked".into(),
            });
            return;
        }

        let target_ip = if is_fake_addr(&dst.ip()) {
            let Some(name) = domain.clone() else {
                let _ = cmd.send(Cmd::StartError {
                    id,
                    error: "captured address without a name".into(),
                });
                return;
            };
            match resolver.resolve(&name).await {
                Some(ip) => ip,
                None => {
                    let _ = cmd.send(Cmd::StartError {
                        id,
                        error: format!("cannot resolve {name}"),
                    });
                    return;
                }
            }
        } else {
            dst.ip()
        };
        let target = SocketAddr::new(target_ip, dst.port());

        let spec = match &matched.action {
            Action::Proxy(name) => {
                match config.proxy(name).and_then(|p| ProxySpec::parse(&p.url).ok()) {
                    Some(spec) => Some(spec),
                    None => {
                        let _ = cmd.send(Cmd::StartError {
                            id,
                            error: format!("proxy {name} is not usable"),
                        });
                        return;
                    }
                }
            }
            _ => None,
        };

        let (up_tx, up_rx) = mpsc::channel::<UpMsg>(128);
        if cmd.send(Cmd::UpReady { id, tx: up_tx }).is_err() {
            return;
        }
        let stream = match &spec {
            Some(spec) => socks5::connect(spec, &resolver, target).await,
            None => tokio::time::timeout(Duration::from_secs(10), TcpStream::connect(target))
                .await
                .map_err(|_| anyhow::anyhow!("connect timed out"))
                .and_then(|result| result.map_err(|e| anyhow::anyhow!(e))),
        };
        match stream {
            Ok(stream) => relay(stream, up_rx, id, cmd).await,
            Err(e) => {
                let _ = cmd.send(Cmd::Down {
                    id,
                    msg: DownMsg::Error(e.to_string()),
                });
            }
        }
    });
}

fn pump_flow(flow: &mut Flow, sockets: &mut SocketSet<'_>) {
    let socket = sockets.get_mut::<tcp::Socket>(flow.handle);

    while socket.can_send() {
        let Some(front) = flow.pending.front_mut() else {
            break;
        };
        if front.is_empty() {
            flow.pending.pop_front();
            continue;
        }
        match socket.send_slice(front) {
            Ok(0) => break,
            Ok(n) => {
                flow.bytes_down += n as u64;
                flow.last_activity = Instant::now();
                flow.pending_bytes = flow.pending_bytes.saturating_sub(n);
                if n >= front.len() {
                    flow.pending.pop_front();
                } else {
                    front.drain(..n);
                    break;
                }
            }
            Err(_) => break,
        }
    }

    if flow.down_eof && flow.pending.is_empty() && !flow.closing && !flow.aborted {
        socket.close();
        flow.closing = true;
    }

    if let Some(tx) = flow.up_tx.as_ref() {
        loop {
            if !socket.can_recv() {
                break;
            }
            let Ok(permit) = tx.try_reserve() else {
                break;
            };
            let mut buf = [0u8; 16 * 1024];
            match socket.recv_slice(&mut buf) {
                Ok(0) => break,
                Ok(n) => {
                    flow.bytes_up += n as u64;
                    flow.last_activity = Instant::now();
                    permit.send(UpMsg::Data(buf[..n].to_vec()));
                }
                Err(_) => break,
            }
        }
    }

    let state = socket.state();
    if matches!(
        state,
        tcp::State::CloseWait | tcp::State::LastAck | tcp::State::Closing
    ) && !flow.app_closed
    {
        if let Some(tx) = flow.up_tx.as_ref() {
            let _ = tx.try_send(UpMsg::Shutdown);
        }
        flow.app_closed = true;
        if state == tcp::State::CloseWait {
            socket.close();
        }
    }
}

fn finish_flow(shared: &Arc<Shared>, flow: Flow) {
    let duration = flow.created.elapsed().as_millis() as u64;
    shared.end_flow(flow.id, flow.bytes_up, flow.bytes_down, duration, flow.error);
}

async fn relay(
    stream: TcpStream,
    mut from_app: mpsc::Receiver<UpMsg>,
    id: u64,
    cmd: mpsc::UnboundedSender<Cmd>,
) {
    stream.set_nodelay(true).ok();
    let (mut reader, mut writer) = stream.into_split();
    let mut up = tokio::spawn(async move {
        while let Some(msg) = from_app.recv().await {
            match msg {
                UpMsg::Data(data) => {
                    if writer.write_all(&data).await.is_err() {
                        break;
                    }
                }
                UpMsg::Shutdown => {
                    let _ = writer.shutdown().await;
                    break;
                }
            }
        }
    });
    let mut down = tokio::spawn(async move {
        let mut buf = vec![0u8; 32 * 1024];
        loop {
            match reader.read(&mut buf).await {
                Ok(0) => {
                    let _ = cmd.send(Cmd::Down {
                        id,
                        msg: DownMsg::Eof,
                    });
                    return;
                }
                Ok(n) => {
                    if cmd
                        .send(Cmd::Down {
                            id,
                            msg: DownMsg::Data(buf[..n].to_vec()),
                        })
                        .is_err()
                    {
                        return;
                    }
                }
                Err(e) => {
                    let _ = cmd.send(Cmd::Down {
                        id,
                        msg: DownMsg::Error(e.to_string()),
                    });
                    return;
                }
            }
        }
    });
    tokio::select! {
        _ = &mut up => {
            let _ = tokio::time::timeout(Duration::from_secs(120), &mut down).await;
        }
        _ = &mut down => {
            up.abort();
        }
    }
}

fn socket_addr(endpoint: IpEndpoint) -> SocketAddr {
    SocketAddr::new(ip_from_smol(endpoint.addr), endpoint.port)
}

fn ip_address(ip: IpAddr) -> IpAddress {
    IpAddress::from(ip)
}

fn ip_from_smol(ip: IpAddress) -> IpAddr {
    IpAddr::from(ip)
}

fn seed() -> u64 {
    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap_or_default();
    now.as_nanos() as u64 ^ (std::process::id() as u64).rotate_left(17)
}
