use anyhow::{bail, Context, Result};
use serde::{Deserialize, Serialize};
use std::fs;
use std::net::IpAddr;
use std::path::PathBuf;
use std::process::Command;

use crate::state::support_dir;

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct DnsBackup {
    pub service: String,
    pub servers: Vec<String>,
}

fn backup_path() -> PathBuf {
    support_dir().join("dns-backup.json")
}

pub fn service_for_interface(iface: &str) -> Option<String> {
    let out = Command::new("/usr/sbin/networksetup")
        .arg("-listnetworkserviceorder")
        .output()
        .ok()?;
    let text = String::from_utf8_lossy(&out.stdout);
    let mut current: Option<String> = None;
    for line in text.lines() {
        let trimmed = line.trim();
        let Some(rest) = trimmed.strip_prefix('(') else {
            continue;
        };
        let Some((index, name)) = rest.split_once(')') else {
            continue;
        };
        if index.trim().parse::<usize>().is_ok() {
            current = Some(name.trim().to_string());
            continue;
        }
        if trimmed.contains("Device:") {
            let device = trimmed
                .split("Device:")
                .nth(1)
                .unwrap_or("")
                .trim()
                .trim_end_matches(')')
                .trim();
            if device == iface {
                return current;
            }
        }
    }
    None
}

pub fn servers_for(service: &str) -> Vec<String> {
    let Ok(out) = Command::new("/usr/sbin/networksetup")
        .args(["-getdnsservers", service])
        .output()
    else {
        return Vec::new();
    };
    String::from_utf8_lossy(&out.stdout)
        .lines()
        .map(|line| line.trim().to_string())
        .filter(|line| line.parse::<IpAddr>().is_ok())
        .collect()
}

pub fn capture(service: &str) -> Result<DnsBackup> {
    let existing = current_backup();
    if let Some(backup) = existing {
        if backup.service == service && is_capturing() {
            return Ok(backup);
        }
    }
    let servers = servers_for(service);
    let backup = DnsBackup {
        service: service.to_string(),
        servers,
    };
    let text = serde_json::to_string_pretty(&backup).unwrap_or_default();
    fs::write(backup_path(), text).context("writing DNS backup")?;
    set_servers(service, &["127.0.0.1".to_string()])?;
    Ok(backup)
}

pub fn set_servers(service: &str, servers: &[String]) -> Result<()> {
    let mut command = Command::new("/usr/sbin/networksetup");
    command.arg("-setdnsservers").arg(service);
    if servers.is_empty() {
        command.arg("empty");
    } else {
        for server in servers {
            command.arg(server);
        }
    }
    let out = command.output().context("running networksetup")?;
    if !out.status.success() {
        bail!(
            "networksetup -setdnsservers {}: {}",
            service,
            String::from_utf8_lossy(&out.stderr).trim()
        );
    }
    Ok(())
}

pub fn current_backup() -> Option<DnsBackup> {
    let text = fs::read_to_string(backup_path()).ok()?;
    serde_json::from_str(&text).ok()
}

pub fn active_resolver_is_localhost() -> bool {
    let Ok(out) = Command::new("/usr/sbin/scutil").arg("--dns").output() else {
        return false;
    };
    let text = String::from_utf8_lossy(&out.stdout);
    let mut in_primary = false;
    for line in text.lines() {
        let trimmed = line.trim();
        if trimmed.starts_with("resolver #1") {
            in_primary = true;
            continue;
        }
        if !in_primary {
            continue;
        }
        if trimmed.starts_with("nameserver[") {
            return trimmed
                .split_once(':')
                .map(|(_, value)| value.trim() == "127.0.0.1")
                .unwrap_or(false);
        }
    }
    false
}

pub fn is_capturing() -> bool {
    service_for_interface(&default_interface_name())
        .map(|service| servers_for(&service).iter().any(|s| s == "127.0.0.1"))
        .unwrap_or(false)
}

pub fn restore_stale() -> bool {
    if let Some(backup) = current_backup() {
        let _ = set_servers(&backup.service, &backup.servers);
        let _ = fs::remove_file(backup_path());
        return true;
    }
    false
}

pub fn restore(backup: &DnsBackup) {
    let _ = set_servers(&backup.service, &backup.servers);
    let _ = fs::remove_file(backup_path());
}

pub fn flush() {
    let _ = Command::new("/usr/bin/dscacheutil").arg("-flushcache").output();
    let _ = Command::new("/usr/bin/killall")
        .args(["-HUP", "mDNSResponder"])
        .output();
}

fn default_interface_name() -> String {
    let Ok(out) = Command::new("/sbin/route")
        .args(["-n", "get", "default"])
        .output()
    else {
        return String::new();
    };
    let text = String::from_utf8_lossy(&out.stdout);
    for line in text.lines() {
        if let Some((key, value)) = line.split_once(':') {
            if key.trim() == "interface" {
                return value.trim().to_string();
            }
        }
    }
    String::new()
}

pub fn system_resolvers() -> Vec<IpAddr> {
    let Ok(out) = Command::new("/usr/sbin/scutil").arg("--dns").output() else {
        return Vec::new();
    };
    let text = String::from_utf8_lossy(&out.stdout);
    let mut list: Vec<IpAddr> = Vec::new();
    for line in text.lines() {
        let Some((key, value)) = line.split_once(':') else {
            continue;
        };
        if !key.trim().starts_with("nameserver[") {
            continue;
        }
        let Ok(ip) = value.trim().parse::<IpAddr>() else {
            continue;
        };
        if ip.is_loopback() || crate::dns::is_fake_addr(&ip) {
            continue;
        }
        if let IpAddr::V6(v6) = ip {
            if v6.is_unicast_link_local() {
                continue;
            }
        }
        if !list.contains(&ip) {
            list.push(ip);
        }
    }
    list
}
