use crate::attr;
use crate::dns::{DnsServer, FakeMap, Resolver};
use crate::model::*;
use crate::routes::{self, Routes};
use crate::stack::{self, StackHandle};
use crate::state::Shared;
use crate::socks5;
use crate::sysdns::{self, DnsBackup};
use crate::tun::{self, Tun};
use std::collections::HashSet;
use std::sync::{Arc, Mutex};
use std::time::Instant;
use tokio::sync::Mutex as AsyncMutex;

struct Engine {
    tun_name: String,
    stack: StackHandle,
    dns: DnsServer,
    _routes: Routes,
    service: Option<String>,
    backup: Option<DnsBackup>,
    watcher: tokio::task::JoinHandle<()>,
    dns_watch: tokio::task::JoinHandle<()>,
}

struct Draining {
    tun_name: String,
    stack: StackHandle,
    routes: Routes,
}

struct Status {
    utun: Option<String>,
    iface: Option<String>,
    since: Option<Instant>,
    error: Option<String>,
    warning: Option<String>,
}

pub struct Daemon {
    pub shared: Arc<Shared>,
    engine: AsyncMutex<Option<Engine>>,
    draining: AsyncMutex<Option<Draining>>,
    status: Mutex<Status>,
}

impl Daemon {
    pub fn new(shared: Arc<Shared>) -> Arc<Daemon> {
        Arc::new(Daemon {
            shared,
            engine: AsyncMutex::new(None),
            draining: AsyncMutex::new(None),
            status: Mutex::new(Status {
                utun: None,
                iface: None,
                since: None,
                error: None,
                warning: None,
            }),
        })
    }

    pub fn snapshot(&self) -> Snapshot {
        let (utun, iface, since, error, warning) = {
            let status = self.status.lock().unwrap_or_else(|e| e.into_inner());
            (
                status.utun.clone(),
                status.iface.clone(),
                status.since,
                status.error.clone(),
                status.warning.clone(),
            )
        };
        let config = self.shared.config();
        Snapshot {
            enabled: utun.is_some(),
            version: VERSION.to_string(),
            utun,
            physical_iface: iface,
            uptime_s: since.map(|t| t.elapsed().as_secs()).unwrap_or(0),
            active_flows: self.shared.active_flows(),
            config_path: self.shared.config_path.to_string_lossy().into_owned(),
            error: error.or(warning),
            dns_capture: sysdns::is_capturing(),
            proxy_count: config.proxies.len(),
            rule_count: config.rules.iter().filter(|r| r.enabled).count(),
        }
    }

    pub fn publish(&self) {
        self.shared
            .emit("state", serde_json::to_value(self.snapshot()).unwrap_or_default());
    }

    fn set_error(&self, error: Option<String>) {
        let mut status = self.status.lock().unwrap_or_else(|e| e.into_inner());
        status.error = error;
        status.warning = None;
    }

    fn set_warning(&self, warning: Option<String>) {
        let mut status = self.status.lock().unwrap_or_else(|e| e.into_inner());
        status.warning = warning;
    }

    pub async fn enable(self: &Arc<Self>) -> Result<(), String> {
        let mut guard = self.engine.lock().await;
        if guard.is_some() {
            return Ok(());
        }
        self.finish_drain().await;
        self.shared.set_force_direct(false);
        let config = self.shared.config();
        config.validate()?;
        if unsafe { libc::geteuid() } != 0 {
            let message = "The Proxit daemon must run as root.".to_string();
            self.set_error(Some(message.clone()));
            self.publish();
            return Err(message);
        }
        if config.proxies.is_empty() {
            let message = "Add a SOCKS5 proxy first.".to_string();
            self.set_error(Some(message.clone()));
            self.publish();
            return Err(message);
        }
        let iface = match routes::default_interface() {
            Ok(iface) => iface,
            Err(e) => {
                self.set_error(Some(e.to_string()));
                self.publish();
                return Err(e.to_string());
            }
        };
        if iface.starts_with("utun") || iface.starts_with("ppp") || iface.starts_with("ipsec") {
            let message = format!(
                "The default route is currently owned by {iface} (a VPN). Turn the VPN off, enable Proxit, then reconnect it."
            );
            self.set_error(Some(message.clone()));
            self.publish();
            return Err(message);
        }

        let upstreams = if sysdns::system_resolvers().is_empty() {
            vec![
                "1.1.1.1".parse().unwrap(),
                "8.8.8.8".parse().unwrap(),
            ]
        } else {
            sysdns::system_resolvers()
        };
        let resolver = Arc::new(Resolver::new(upstreams));
        let map = Arc::new(Mutex::new(FakeMap::new()));

        let tun = match Tun::create() {
            Ok(tun) => tun,
            Err(e) => {
                self.set_error(Some(format!("Creating the tunnel failed: {e}")));
                self.publish();
                return Err(e.to_string());
            }
        };
        let tun_name = tun.name.clone();
        if let Err(e) = tun::configure(&tun_name) {
            self.set_error(Some(format!("Configuring {tun_name} failed: {e}")));
            self.publish();
            tun::destroy(&tun_name);
            return Err(e.to_string());
        }
        let routes = match routes::install(&tun_name) {
            Ok(routes) => routes,
            Err(e) => {
                self.set_error(Some(format!("Installing routes failed: {e}")));
                self.publish();
                tun::destroy(&tun_name);
                return Err(e.to_string());
            }
        };

        let stack = stack::spawn(tun, self.shared.clone(), map.clone(), resolver.clone());
        let dns = match DnsServer::start(self.shared.clone(), map.clone(), resolver.clone()).await {
            Ok(dns) => dns,
            Err(e) => {
                stack.stop().await;
                drop(routes);
                tun::destroy(&tun_name);
                let message = format!(
                    "Cannot start the DNS gatekeeper on 127.0.0.1:53 ({e}). Another DNS service may be using it."
                );
                self.set_error(Some(message.clone()));
                self.publish();
                return Err(message);
            }
        };

        let service = sysdns::service_for_interface(&iface);
        let backup = if config.capture_system_dns {
            match &service {
                Some(service) => match sysdns::capture(service) {
                    Ok(backup) => Some(backup),
                    Err(e) => {
                        self.set_warning(Some(format!(
                            "DNS capture is off: {e}. Only domains resolved through the tunnel will be proxied."
                        )));
                        None
                    }
                },
                None => {
                    self.set_warning(Some(
                        "No network service was found for the active interface; DNS capture is off."
                            .to_string(),
                    ));
                    None
                }
            }
        } else {
            self.set_warning(Some(
                "System DNS capture is disabled; rule matching will not see ordinary queries."
                    .to_string(),
            ));
            None
        };
        sysdns::flush();
        let mut resolver_ready = false;
        for _ in 0..25 {
            if sysdns::active_resolver_is_localhost() {
                resolver_ready = true;
                break;
            }
            tokio::time::sleep(std::time::Duration::from_millis(100)).await;
        }
        tokio::time::sleep(std::time::Duration::from_millis(150)).await;
        sysdns::flush();
        if !resolver_ready {
            self.shared.log(
                "warn",
                "system DNS has not switched to Proxit yet; another resolver (VPN?) may be in control",
            );
        }

        let watcher = spawn_exclusion_watch(self.shared.clone());
        let dns_watch = spawn_dns_watch(service.clone(), self.shared.clone());
        {
            let mut status = self.status.lock().unwrap_or_else(|e| e.into_inner());
            status.utun = Some(tun_name.clone());
            status.iface = Some(iface.clone());
            status.since = Some(Instant::now());
            status.error = None;
        }
        self.shared.log(
            "info",
            format!(
                "routing enabled: tunnel {tun_name} via {iface}, {} proxy, {} rule(s)",
                config.proxies.len(),
                config.rules.len()
            ),
        );
        *guard = Some(Engine {
            tun_name,
            stack,
            dns,
            _routes: routes,
            service,
            backup,
            watcher,
            dns_watch,
        });
        self.publish();
        Ok(())
    }

    pub async fn disable_with_grace(self: &Arc<Self>, grace_ms: u64) {
        let mut guard = self.engine.lock().await;
        let Some(engine) = guard.take() else {
            drop(guard);
            self.finish_drain().await;
            self.publish();
            return;
        };
        let Engine {
            tun_name,
            stack,
            dns,
            _routes: routes,
            service,
            backup,
            watcher,
            dns_watch,
        } = engine;
        watcher.abort();
        dns_watch.abort();
        if let Some(backup) = &backup {
            sysdns::restore(backup);
        } else if service.is_some() {
            sysdns::restore_stale();
        }
        sysdns::flush();
        dns.stop().await;
        {
            let mut status = self.status.lock().unwrap_or_else(|e| e.into_inner());
            status.utun = None;
            status.since = None;
            status.warning = None;
        }
        self.shared.log(
            "info",
            format!("routing disabled ({tun_name}{})", if grace_ms > 0 { ", draining" } else { "" }),
        );
        self.publish();
        if grace_ms == 0 {
            stack.stop().await;
            let mut routes = routes;
            routes.remove();
            tun::destroy(&tun_name);
            self.shared.set_force_direct(false);
            self.shared.set_excluded(HashSet::new());
            sysdns::flush();
            return;
        }
        self.shared.set_force_direct(true);
        *self.draining.lock().await = Some(Draining {
            tun_name,
            stack,
            routes,
        });
        let daemon = self.clone();
        tokio::spawn(async move {
            tokio::time::sleep(std::time::Duration::from_millis(grace_ms)).await;
            daemon.finish_drain().await;
            daemon.publish();
        });
    }

    pub async fn finish_drain(self: &Arc<Self>) {
        let mut slot = self.draining.lock().await;
        let Some(drain) = slot.take() else {
            return;
        };
        drain.stack.stop().await;
        let mut routes = drain.routes;
        routes.remove();
        tun::destroy(&drain.tun_name);
        self.shared.set_force_direct(false);
        self.shared.set_excluded(HashSet::new());
        sysdns::flush();
    }

    pub async fn refresh_dns(&self) {
        {
            let guard = self.engine.lock().await;
            if let Some(engine) = guard.as_ref() {
                if let Some(service) = &engine.service {
                    let _ = sysdns::set_servers(service, &["127.0.0.1".to_string()]);
                }
            }
        }
        sysdns::flush();
        tokio::time::sleep(std::time::Duration::from_millis(120)).await;
        sysdns::flush();
    }

    pub async fn test_proxy(&self, name: &str) -> ProbeResult {
        let config = self.shared.config();
        let Some(proxy) = config.proxy(name) else {
            return ProbeResult {
                ok: false,
                latency_ms: 0,
                detail: format!("unknown proxy {name}"),
            };
        };
        let spec = match ProxySpec::parse(&proxy.url) {
            Ok(spec) => spec,
            Err(e) => {
                return ProbeResult {
                    ok: false,
                    latency_ms: 0,
                    detail: e,
                }
            }
        };
        let upstreams = {
            let list = sysdns::system_resolvers();
            if list.is_empty() {
                vec!["1.1.1.1".parse().unwrap(), "8.8.8.8".parse().unwrap()]
            } else {
                list
            }
        };
        let resolver = Arc::new(Resolver::new(upstreams));
        let target: std::net::SocketAddr = "1.1.1.1:443".parse().unwrap();
        let started = Instant::now();
        let result = tokio::time::timeout(
            std::time::Duration::from_secs(8),
            socks5::connect(&spec, &resolver, target),
        )
        .await;
        let latency_ms = started.elapsed().as_millis() as u64;
        match result {
            Ok(Ok(_)) => ProbeResult {
                ok: true,
                latency_ms,
                detail: "SOCKS5 handshake and TCP CONNECT to 1.1.1.1:443 succeeded".to_string(),
            },
            Ok(Err(e)) => ProbeResult {
                ok: false,
                latency_ms,
                detail: e.to_string(),
            },
            Err(_) => ProbeResult {
                ok: false,
                latency_ms,
                detail: "timed out after 8s".into(),
            },
        }
    }

    pub fn check(&self, app: Option<String>, domain: Option<String>, port: Option<u16>) -> CheckResult {
        let app = app.filter(|a| !a.trim().is_empty());
        let domain = domain.filter(|d| !d.trim().is_empty());
        let facts = Facts {
            bundle_id: app.clone(),
            app_name: app.clone(),
            app_path: app.clone(),
            domain: domain.clone(),
            port: port.unwrap_or(443),
        };
        let config = self.shared.config();
        let matched = config.match_flow(&facts);
        CheckResult {
            app,
            domain,
            port: facts.port,
            rule: matched.rule,
            action: matched.action.as_str().to_string(),
        }
    }

    pub fn stats(&self) -> Stats {
        self.shared.stats()
    }
}

fn spawn_dns_watch(service: Option<String>, shared: Arc<Shared>) -> tokio::task::JoinHandle<()> {
    tokio::spawn(async move {
        let Some(service) = service else {
            return;
        };
        let mut warned = false;
        loop {
            tokio::time::sleep(std::time::Duration::from_secs(8)).await;
            if sysdns::active_resolver_is_localhost() {
                warned = false;
                continue;
            }
            let _ = sysdns::set_servers(&service, &["127.0.0.1".to_string()]);
            sysdns::flush();
            if !warned {
                shared.log(
                    "warn",
                    "the system DNS changed; re-applied Proxit's resolver",
                );
                warned = true;
            }
        }
    })
}

fn spawn_exclusion_watch(shared: Arc<Shared>) -> tokio::task::JoinHandle<()> {
    tokio::spawn(async move {
        loop {
            let config = shared.config();
            let mut excluded = HashSet::new();
            excluded.insert(std::process::id() as i32);
            for proxy in &config.proxies {
                let Ok(spec) = ProxySpec::parse(&proxy.url) else {
                    continue;
                };
                if spec.is_loopback() {
                    if let Some(pid) = attr::pid_listening_on(spec.port) {
                        excluded.insert(pid);
                    }
                }
            }
            shared.set_excluded(excluded);
            tokio::time::sleep(std::time::Duration::from_secs(10)).await;
        }
    })
}
