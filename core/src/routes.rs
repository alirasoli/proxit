use anyhow::{bail, Context, Result};
use std::process::Command;

pub const FAKE_V4: &str = "198.18.0.0/15";
pub const FAKE_V6: &str = "fd00:64::/32";

pub fn default_interface() -> Result<String> {
    let out = Command::new("/sbin/route")
        .args(["-n", "get", "default"])
        .output()
        .context("running route -n get default")?;
    let text = String::from_utf8_lossy(&out.stdout);
    for line in text.lines() {
        if let Some((key, value)) = line.split_once(':') {
            if key.trim() == "interface" {
                return Ok(value.trim().to_string());
            }
        }
    }
    bail!("no default route; connect to a network first")
}

pub fn ensure_clean() {
    for _ in 0..4 {
        delete(FAKE_V4, false);
        delete(FAKE_V6, true);
    }
}

pub fn install(utun: &str) -> Result<Routes> {
    ensure_clean();
    let mut routes = Routes { installed: false };
    route(&["-n", "add", "-net", FAKE_V4, "-interface", utun])?;
    route(&["-n", "add", "-inet6", "-net", FAKE_V6, "-interface", utun])
        .or_else(|_| route(&["-n", "add", "-net", FAKE_V6, "-interface", utun]))?;
    routes.installed = true;
    Ok(routes)
}

fn route(args: &[&str]) -> Result<()> {
    let out = Command::new("/sbin/route").args(args).output()?;
    if !out.status.success() {
        let stderr = String::from_utf8_lossy(&out.stderr).trim().to_string();
        if !stderr.contains("File exists") {
            bail!("route {:?}: {stderr}", args);
        }
    }
    Ok(())
}

fn delete(net: &str, inet6: bool) {
    let mut args: Vec<&str> = vec!["-n", "delete"];
    if inet6 {
        args.push("-inet6");
    }
    args.extend_from_slice(&["-net", net]);
    let _ = Command::new("/sbin/route").args(&args).output();
}

pub struct Routes {
    installed: bool,
}

impl Routes {
    pub fn remove(&mut self) {
        if !self.installed {
            return;
        }
        delete(FAKE_V4, false);
        delete(FAKE_V6, true);
        self.installed = false;
    }
}

impl Drop for Routes {
    fn drop(&mut self) {
        self.remove();
    }
}

