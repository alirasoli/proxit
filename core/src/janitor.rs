use crate::control;
use crate::routes;
use crate::state;
use crate::sysdns;
use std::io::Read;
use std::process::{ChildStdin, Command, Stdio};
use std::time::Duration;

pub fn spawn() -> Option<ChildStdin> {
    let exe = std::env::current_exe().ok()?;
    let mut child = Command::new(exe)
        .arg("--janitor")
        .arg(std::process::id().to_string())
        .stdin(Stdio::piped())
        .stdout(Stdio::null())
        .stderr(Stdio::inherit())
        .spawn()
        .ok()?;
    child.stdin.take()
}

pub fn run_janitor(_parent_pid: i32) {
    let mut stdin = std::io::stdin();
    let mut buffer = [0u8; 64];
    loop {
        match stdin.read(&mut buffer) {
            Ok(0) => break,
            Ok(_) => {}
            Err(_) => break,
        }
    }
    std::thread::sleep(Duration::from_millis(400));
    cleanup_stale();
}

pub fn cleanup_stale() -> bool {
    let socket = state::socket_path();
    if control::probe_sync(&socket) {
        return false;
    }
    routes::ensure_clean();
    let restored = sysdns::restore_stale();
    let _ = std::fs::remove_file(&socket);
    if restored {
        sysdns::flush();
    }
    true
}
