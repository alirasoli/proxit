mod attr;
mod control;
mod daemon;
mod dns;
mod janitor;
mod model;
mod routes;
mod socks5;
mod stack;
mod state;
mod sysdns;
mod tun;

use model::VERSION;
use tokio::signal::unix::{signal, SignalKind};

const USAGE: &str = "\
proxit-core - per-app and per-domain SOCKS5 router for macOS

USAGE:
    proxit-core [OPTIONS]

OPTIONS:
    --socket <path>     control socket (default /var/run/com.ayport.proxit.sock)
    --config <path>     config file (default /Library/Application Support/Proxit/config.json)
    --enable            arm routing at startup
    --log-level <lvl>   error | warn | info | debug
    --cleanup           remove routes and restore DNS from a previous run
    --version           print the version
    --help              print this help
";

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    if flag(&args, "--help") || flag(&args, "-h") {
        println!("{USAGE}");
        return Ok(());
    }
    if flag(&args, "--version") || flag(&args, "-V") {
        println!("proxit-core {VERSION}");
        return Ok(());
    }
    if let Some(pid) = value(&args, "--janitor") {
        let pid = pid.parse().unwrap_or(0);
        janitor::run_janitor(pid);
        return Ok(());
    }
    if flag(&args, "--cleanup") {
        let cleaned = janitor::cleanup_stale();
        println!("cleanup complete ({})", if cleaned { "acted" } else { "another daemon is running" });
        return Ok(());
    }
    if let Some(path) = value(&args, "--config") {
        std::env::set_var("PROXIT_CONFIG", path);
    }
    if let Some(path) = value(&args, "--socket") {
        std::env::set_var("PROXIT_SOCKET", path);
    }
    if let Some(level) = value(&args, "--log-level") {
        std::env::set_var("PROXIT_LOG", level);
    }

    state::ensure_dirs();
    let config_path = state::config_path();
    let config = state::load_config(&config_path);
    if let Err(e) = config.validate() {
        eprintln!("config warning: {e}");
    }
    let socket = state::socket_path();
    if control::probe(&socket).await {
        eprintln!("proxit-core is already running on {socket}");
        return Ok(());
    }
    janitor::cleanup_stale();

    let shared = state::Shared::new(config, config_path);
    let daemon = daemon::Daemon::new(shared.clone());
    let listener = control::bind(&socket).await?;
    let _janitor = janitor::spawn();

    shared.log("info", format!("proxit-core {VERSION} ready on {socket}"));

    let server = tokio::spawn(control::serve(listener, daemon.clone()));

    if flag(&args, "--enable") {
        if let Err(e) = daemon.enable().await {
            shared.log("error", format!("startup enable failed: {e}"));
        }
    }

    let mut term = signal(SignalKind::terminate())?;
    let mut hup = signal(SignalKind::hangup())?;
    tokio::select! {
        _ = tokio::signal::ctrl_c() => {}
        _ = term.recv() => {}
        _ = hup.recv() => {}
        _ = server => {}
    }

    shared.log("info", "shutting down");
    daemon.disable_with_grace(0).await;
    let _ = std::fs::remove_file(&socket);
    Ok(())
}

fn flag(args: &[String], name: &str) -> bool {
    args.iter().any(|a| a == name)
}

fn value(args: &[String], name: &str) -> Option<String> {
    args.iter()
        .position(|a| a == name)
        .and_then(|i| args.get(i + 1))
        .cloned()
}
