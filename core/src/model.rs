use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::net::IpAddr;
use std::time::{SystemTime, UNIX_EPOCH};

pub const VERSION: &str = env!("CARGO_PKG_VERSION");

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(default)]
pub struct Proxy {
    pub name: String,
    pub url: String,
}

impl Default for Proxy {
    fn default() -> Self {
        Self {
            name: String::new(),
            url: String::new(),
        }
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(default)]
pub struct Rule {
    pub id: String,
    pub name: String,
    pub enabled: bool,
    pub apps: Vec<String>,
    pub domains: Vec<String>,
    pub ports: Vec<String>,
    pub action: String,
}

impl Default for Rule {
    fn default() -> Self {
        Self {
            id: String::new(),
            name: String::new(),
            enabled: true,
            apps: Vec::new(),
            domains: Vec::new(),
            ports: Vec::new(),
            action: Action::Direct.as_str().to_string(),
        }
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(default)]
pub struct Config {
    pub proxies: Vec<Proxy>,
    pub rules: Vec<Rule>,
    pub default: String,
    pub capture_system_dns: bool,
    pub log_to_disk: bool,
}

impl Default for Config {
    fn default() -> Self {
        Self {
            proxies: Vec::new(),
            rules: Vec::new(),
            default: Action::Direct.as_str().to_string(),
            capture_system_dns: true,
            log_to_disk: true,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Action {
    Direct,
    Block,
    Proxy(String),
}

impl Action {
    pub fn as_str(&self) -> &str {
        match self {
            Action::Direct => "direct",
            Action::Block => "block",
            Action::Proxy(name) => name,
        }
    }

    pub fn parse(value: &str) -> Action {
        match value.trim().to_ascii_lowercase().as_str() {
            "" | "direct" => Action::Direct,
            "block" | "deny" => Action::Block,
            _ => Action::Proxy(value.trim().to_string()),
        }
    }
}

#[derive(Clone, Debug, Default)]
pub struct Facts {
    pub bundle_id: Option<String>,
    pub app_name: Option<String>,
    pub app_path: Option<String>,
    pub domain: Option<String>,
    pub port: u16,
}

#[derive(Clone, Debug)]
pub struct Matched {
    pub rule: Option<String>,
    pub action: Action,
}

impl Config {
    pub fn proxy(&self, name: &str) -> Option<&Proxy> {
        self.proxies.iter().find(|p| p.name == name)
    }

    pub fn validate(&self) -> Result<(), String> {
        if !self.proxies.is_empty() && self.proxies.iter().any(|p| p.name.trim().is_empty()) {
            return Err("every proxy needs a name".into());
        }
        for proxy in &self.proxies {
            ProxySpec::parse(&proxy.url)
                .map_err(|e| format!("proxy {}: {e}", proxy.name))?;
        }
        for rule in &self.rules {
            if rule.id.trim().is_empty() {
                return Err("every rule needs an id".into());
            }
            if let Action::Proxy(name) = Action::parse(&rule.action) {
                if self.proxy(&name).is_none() {
                    return Err(format!("rule {} points at unknown proxy {}", rule.id, name));
                }
            }
            for port in &rule.ports {
                parse_port(port).map_err(|e| format!("rule {}: {e}", rule.id))?;
            }
        }
        let action = Action::parse(&self.default);
        if let Action::Proxy(name) = action {
            if self.proxy(&name).is_none() {
                return Err(format!("default action points at unknown proxy {name}"));
            }
        }
        Ok(())
    }

    pub fn match_flow(&self, facts: &Facts) -> Matched {
        for rule in &self.rules {
            if !rule.enabled {
                continue;
            }
            if rule_matches(rule, facts) {
                return Matched {
                    rule: Some(rule.id.clone()),
                    action: Action::parse(&rule.action),
                };
            }
        }
        Matched {
            rule: None,
            action: Action::parse(&self.default),
        }
    }

    pub fn match_dns(&self, facts: &Facts) -> Matched {
        for rule in &self.rules {
            if !rule.enabled {
                continue;
            }
            if rule_matches_for_dns(rule, facts) {
                return Matched {
                    rule: Some(rule.id.clone()),
                    action: Action::parse(&rule.action),
                };
            }
        }
        Matched {
            rule: None,
            action: Action::parse(&self.default),
        }
    }
}

fn rule_matches(rule: &Rule, facts: &Facts) -> bool {
    if rule.apps.is_empty() && rule.domains.is_empty() && rule.ports.is_empty() {
        return false;
    }
    if !rule.apps.is_empty() && !rule.apps.iter().any(|p| app_matches(p, facts)) {
        return false;
    }
    if !rule.domains.is_empty() {
        let Some(domain) = facts.domain.as_deref() else {
            return false;
        };
        if !rule.domains.iter().any(|p| domain_matches(p, domain)) {
            return false;
        }
    }
    if !rule.ports.is_empty() && !rule.ports.iter().any(|p| port_matches(p, facts.port)) {
        return false;
    }
    true
}

fn rule_matches_for_dns(rule: &Rule, facts: &Facts) -> bool {
    if rule.apps.is_empty() && rule.domains.is_empty() && rule.ports.is_empty() {
        return false;
    }
    if !rule.apps.is_empty() && !rule.apps.iter().any(|p| app_matches(p, facts)) {
        return false;
    }
    if !rule.domains.is_empty() {
        let Some(domain) = facts.domain.as_deref() else {
            return false;
        };
        if !rule.domains.iter().any(|p| domain_matches(p, domain)) {
            return false;
        }
    }
    true
}

fn app_matches(pattern: &str, facts: &Facts) -> bool {
    let pattern = pattern.trim().to_ascii_lowercase();
    if pattern.is_empty() {
        return false;
    }
    if let Some(bundle) = facts.bundle_id.as_deref() {
        let bundle = bundle.to_ascii_lowercase();
        if bundle == pattern || bundle.starts_with(&format!("{pattern}.")) {
            return true;
        }
    }
    if let Some(name) = facts.app_name.as_deref() {
        let name = name.to_ascii_lowercase();
        if name == pattern || name.starts_with(&format!("{pattern} ")) {
            return true;
        }
    }
    let Some(path) = facts.app_path.as_deref() else {
        return false;
    };
    let path = path.to_ascii_lowercase();
    let file = path.rsplit('/').next().unwrap_or(&path);
    if file == pattern {
        return true;
    }
    glob_match(&pattern, &path)
}

fn domain_matches(pattern: &str, domain: &str) -> bool {
    let mut pattern = pattern.trim().to_ascii_lowercase();
    let domain = domain.trim_end_matches('.').to_ascii_lowercase();
    if pattern.is_empty() {
        return false;
    }
    if let Some(rest) = pattern.strip_prefix("*.") {
        return domain == rest || domain.ends_with(&format!(".{rest}"));
    }
    if let Some(rest) = pattern.strip_suffix(".*") {
        return domain == rest || domain.starts_with(&format!("{rest}."));
    }
    if pattern == "*" {
        return true;
    }
    if !pattern.contains('*') && !pattern.contains('?') {
        return domain == pattern;
    }
    pattern.make_ascii_lowercase();
    glob_match(&pattern, &domain)
}

fn glob_match(pattern: &str, text: &str) -> bool {
    let p: Vec<char> = pattern.chars().collect();
    let t: Vec<char> = text.chars().collect();
    let mut pi = 0usize;
    let mut ti = 0usize;
    let mut star: Option<usize> = None;
    let mut mark = 0usize;
    while ti < t.len() {
        if pi < p.len() && (p[pi] == '?' || p[pi] == t[ti]) {
            pi += 1;
            ti += 1;
        } else if pi < p.len() && p[pi] == '*' {
            star = Some(pi);
            mark = ti;
            pi += 1;
        } else if let Some(s) = star {
            pi = s + 1;
            mark += 1;
            ti = mark;
        } else {
            return false;
        }
    }
    while pi < p.len() && p[pi] == '*' {
        pi += 1;
    }
    pi == p.len()
}

fn parse_port(value: &str) -> Result<(u16, u16), String> {
    let value = value.trim();
    if let Some((a, b)) = value.split_once('-') {
        let lo: u16 = a.trim().parse().map_err(|_| format!("bad port range {value}"))?;
        let hi: u16 = b.trim().parse().map_err(|_| format!("bad port range {value}"))?;
        if lo == 0 || lo > hi {
            return Err(format!("bad port range {value}"));
        }
        return Ok((lo, hi));
    }
    let port: u16 = value.parse().map_err(|_| format!("bad port {value}"))?;
    if port == 0 {
        return Err(format!("bad port {value}"));
    }
    Ok((port, port))
}

fn port_matches(pattern: &str, port: u16) -> bool {
    match parse_port(pattern) {
        Ok((lo, hi)) => port >= lo && port <= hi,
        Err(_) => false,
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct ProxySpec {
    pub host: String,
    pub port: u16,
    pub username: Option<String>,
    pub password: Option<String>,
}

impl ProxySpec {
    pub fn parse(url: &str) -> Result<ProxySpec, String> {
        let rest = url
            .trim()
            .strip_prefix("socks5://")
            .or_else(|| url.trim().strip_prefix("socks5h://"))
            .or_else(|| url.trim().strip_prefix("socks://"))
            .ok_or_else(|| "expected socks5://host:port".to_string())?;
        let (auth, hostport) = match rest.rsplit_once('@') {
            Some((auth, hostport)) => (Some(auth), hostport),
            None => (None, rest),
        };
        let hostport = hostport.trim_end_matches('/');
        let (host, port) = if let Some(inner) = hostport.strip_prefix('[') {
            let (host, tail) = inner
                .split_once(']')
                .ok_or_else(|| "unclosed IPv6 host".to_string())?;
            let port = tail.strip_prefix(':').unwrap_or("1080");
            (host.to_string(), port)
        } else {
            match hostport.rsplit_once(':') {
                Some((host, port)) => (host.to_string(), port),
                None => (hostport.to_string(), "1080"),
            }
        };
        if host.is_empty() {
            return Err("missing proxy host".into());
        }
        let port: u16 = port.parse().map_err(|_| format!("bad proxy port {port}"))?;
        let (username, password) = match auth {
            Some(auth) => match auth.split_once(':') {
                Some((user, pass)) => (Some(user.to_string()), Some(pass.to_string())),
                None => (Some(auth.to_string()), None),
            },
            None => (None, None),
        };
        Ok(ProxySpec {
            host,
            port,
            username,
            password,
        })
    }

    pub fn is_loopback(&self) -> bool {
        self.host.eq_ignore_ascii_case("localhost")
            || self
                .host
                .parse::<IpAddr>()
                .map(|ip| ip.is_loopback())
                .unwrap_or(false)
    }
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub struct FlowRecord {
    pub id: u64,
    pub ts_ms: u64,
    pub app: Option<String>,
    pub bundle_id: Option<String>,
    pub domain: Option<String>,
    pub target: String,
    pub port: u16,
    pub proto: String,
    pub rule: Option<String>,
    pub action: String,
    pub confidence: String,
    pub bytes_up: u64,
    pub bytes_down: u64,
    pub duration_ms: u64,
    pub error: Option<String>,
}

pub fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Snapshot {
    pub enabled: bool,
    pub version: String,
    pub utun: Option<String>,
    pub physical_iface: Option<String>,
    pub uptime_s: u64,
    pub active_flows: u32,
    pub config_path: String,
    pub error: Option<String>,
    pub dns_capture: bool,
    pub proxy_count: usize,
    pub rule_count: usize,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub struct TopEntry {
    pub name: String,
    pub count: u64,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub struct Stats {
    pub total_flows: u64,
    pub proxied: u64,
    pub direct: u64,
    pub blocked: u64,
    pub bytes_up: u64,
    pub bytes_down: u64,
    pub per_rule: HashMap<String, u64>,
    pub top_apps: Vec<TopEntry>,
    pub top_domains: Vec<TopEntry>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct ProbeResult {
    pub ok: bool,
    pub latency_ms: u64,
    pub detail: String,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct CheckResult {
    pub app: Option<String>,
    pub domain: Option<String>,
    pub port: u16,
    pub rule: Option<String>,
    pub action: String,
}

#[cfg(test)]
mod tests {
    use super::*;

    fn facts(domain: &str) -> Facts {
        Facts {
            bundle_id: Some("notion.id.helper".into()),
            app_name: Some("Notion".into()),
            app_path: Some("/Applications/Notion.app/Contents/MacOS/Notion".into()),
            domain: Some(domain.into()),
            port: 443,
        }
    }

    #[test]
    fn domain_patterns() {
        assert!(domain_matches("*.example.com", "example.com"));
        assert!(domain_matches("*.example.com", "api.example.com"));
        assert!(!domain_matches("*.example.com", "notexample.com"));
        assert!(domain_matches("example.com", "example.com"));
        assert!(!domain_matches("example.com", "api.example.com"));
    }

    #[test]
    fn app_patterns_cover_helpers_and_paths() {
        let f = facts("example.com");
        assert!(app_matches("notion.id", &f));
        assert!(app_matches("Notion", &f));
        assert!(app_matches("/Applications/Notion.app/*", &f));
        assert!(!app_matches("com.brave.Browser", &f));
    }

    #[test]
    fn port_ranges() {
        assert!(port_matches("443", 443));
        assert!(port_matches("8000-8100", 8050));
        assert!(!port_matches("8000-8100", 9000));
    }

    #[test]
    fn first_match_wins_and_empty_rules_are_inert() {
        let mut config = Config::default();
        config.proxies.push(Proxy {
            name: "p".into(),
            url: "socks5://127.0.0.1:1080".into(),
        });
        config.rules.push(Rule {
            id: "empty".into(),
            name: "empty".into(),
            enabled: true,
            apps: vec![],
            domains: vec![],
            ports: vec![],
            action: "p".into(),
        });
        config.rules.push(Rule {
            id: "any".into(),
            name: "any".into(),
            enabled: true,
            apps: vec![],
            domains: vec!["*".into()],
            ports: vec![],
            action: "p".into(),
        });
        let matched = config.match_flow(&facts("example.com"));
        assert_eq!(matched.action, Action::Proxy("p".into()));
        assert_eq!(matched.rule.as_deref(), Some("any"));

        config.rules.remove(1);
        let fallback = config.match_flow(&facts("example.com"));
        assert_eq!(fallback.action, Action::Direct);
        assert!(fallback.rule.is_none());
    }

    #[test]
    fn proxy_specs() {
        let spec = ProxySpec::parse("socks5://user:pass@127.0.0.1:10808").unwrap();
        assert_eq!(spec.host, "127.0.0.1");
        assert_eq!(spec.port, 10808);
        assert_eq!(spec.username.as_deref(), Some("user"));
        assert_eq!(spec.password.as_deref(), Some("pass"));
        assert!(ProxySpec::parse("socks5://localhost").unwrap().is_loopback());
        assert!(ProxySpec::parse("http://127.0.0.1:1").is_err());
    }

    #[test]
    fn config_validation_rejects_unknown_proxies() {
        let mut config = Config::default();
        config.rules.push(Rule {
            id: "x".into(),
            name: "x".into(),
            enabled: true,
            apps: vec![],
            domains: vec!["example.com".into()],
            ports: vec![],
            action: "missing".into(),
        });
        assert!(config.validate().is_err());
    }
}
