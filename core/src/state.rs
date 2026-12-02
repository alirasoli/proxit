use crate::model::*;
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex, RwLock};
use tokio::sync::broadcast;

pub fn support_dir() -> PathBuf {
    if let Ok(path) = std::env::var("PROXIT_SUPPORT") {
        return PathBuf::from(path);
    }
    PathBuf::from("/Library/Application Support/Proxit")
}

pub fn config_path() -> PathBuf {
    if let Ok(path) = std::env::var("PROXIT_CONFIG") {
        return PathBuf::from(path);
    }
    support_dir().join("config.json")
}

pub fn socket_path() -> String {
    std::env::var("PROXIT_SOCKET")
        .unwrap_or_else(|_| "/var/run/com.ayport.proxit.sock".to_string())
}

pub fn ensure_dirs() {
    let _ = fs::create_dir_all(support_dir());
}

pub fn load_config(path: &Path) -> Config {
    match fs::read_to_string(path) {
        Ok(text) => match serde_json::from_str::<Config>(&text) {
            Ok(cfg) => cfg,
            Err(e) => {
                eprintln!("config parse failed: {e}");
                Config::default()
            }
        },
        Err(_) => Config::default(),
    }
}

pub fn save_config(path: &Path, cfg: &Config) -> std::io::Result<()> {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent)?;
    }
    let text = serde_json::to_string_pretty(cfg).unwrap_or_else(|_| "{}".into());
    let tmp = path.with_extension("json.tmp");
    fs::write(&tmp, text)?;
    fs::rename(tmp, path)?;
    Ok(())
}

pub struct Shared {
    pub config: RwLock<Config>,
    pub config_path: PathBuf,
    pub next_id: AtomicU64,
    pub events: broadcast::Sender<Value>,
    force_direct: AtomicBool,
    history: Mutex<Vec<FlowRecord>>,
    live: Mutex<HashMap<u64, FlowRecord>>,
    stats: Mutex<Stats>,
    excluded: RwLock<HashSet<i32>>,
}

impl Shared {
    pub fn new(config: Config, config_path: PathBuf) -> Arc<Shared> {
        let (events, _) = broadcast::channel(1024);
        Arc::new(Shared {
            config: RwLock::new(config),
            config_path,
            next_id: AtomicU64::new(1),
            events,
            force_direct: AtomicBool::new(false),
            history: Mutex::new(Vec::new()),
            live: Mutex::new(HashMap::new()),
            stats: Mutex::new(Stats::default()),
            excluded: RwLock::new(HashSet::new()),
        })
    }

    pub fn config(&self) -> Config {
        self.config
            .read()
            .map(|c| c.clone())
            .unwrap_or_default()
    }

    pub fn set_config(&self, cfg: Config) -> Result<(), String> {
        save_config(&self.config_path, &cfg).map_err(|e| format!("saving config: {e}"))?;
        if let Ok(mut current) = self.config.write() {
            *current = cfg;
        }
        Ok(())
    }

    pub fn emit(&self, event: &str, data: Value) {
        let _ = self.events.send(json!({ "event": event, "data": data }));
    }

    pub fn log(&self, level: &str, message: impl Into<String>) {
        if level == "debug" && std::env::var("PROXIT_DEBUG").is_err() {
            return;
        }
        let message = message.into();
        eprintln!("[{}] {level}: {message}", timestamp());
        self.emit("log", json!({ "level": level, "message": message }));
    }

    pub fn set_force_direct(&self, value: bool) {
        self.force_direct.store(value, Ordering::SeqCst);
    }

    pub fn force_direct(&self) -> bool {
        self.force_direct.load(Ordering::SeqCst)
    }

    pub fn set_excluded(&self, pids: HashSet<i32>) {
        if let Ok(mut current) = self.excluded.write() {
            *current = pids;
        }
    }

    pub fn is_excluded(&self, pid: i32) -> bool {
        self.excluded
            .read()
            .map(|s| s.contains(&pid))
            .unwrap_or(false)
    }

    pub fn begin_flow(&self, mut record: FlowRecord) {
        let action = record.action.clone();
        let app = record.app.clone().unwrap_or_else(|| "unknown".into());
        let domain = record.domain.clone().unwrap_or_else(|| record.target.clone());
        let rule = record.rule.clone();
        {
            let mut stats = self.stats.lock().unwrap_or_else(|e| e.into_inner());
            stats.total_flows += 1;
            if action == "direct" {
                stats.direct += 1;
            } else if action == "block" {
                stats.blocked += 1;
            } else {
                stats.proxied += 1;
            }
            if let Some(rule) = rule {
                *stats.per_rule.entry(rule).or_insert(0) += 1;
            }
            bump(&mut stats.top_apps, app, 8);
            bump(&mut stats.top_domains, domain, 8);
        }
        record.bytes_up = 0;
        record.bytes_down = 0;
        record.duration_ms = 0;
        self.emit("flow", serde_json::to_value(&record).unwrap_or(Value::Null));
        if let Ok(mut live) = self.live.lock() {
            live.insert(record.id, record);
        }
    }

    pub fn end_flow(&self, id: u64, up: u64, down: u64, duration_ms: u64, error: Option<String>) {
        let record = {
            let mut live = self.live.lock().unwrap_or_else(|e| e.into_inner());
            live.remove(&id).map(|mut record| {
                record.bytes_up = up;
                record.bytes_down = down;
                record.duration_ms = duration_ms;
                record.error = error;
                record
            })
        };
        let Some(record) = record else {
            return;
        };
        {
            let mut stats = self.stats.lock().unwrap_or_else(|e| e.into_inner());
            stats.bytes_up += up;
            stats.bytes_down += down;
        }
        {
            let mut history = self.history.lock().unwrap_or_else(|e| e.into_inner());
            history.push(record.clone());
            let overflow = history.len().saturating_sub(600);
            if overflow > 0 {
                history.drain(0..overflow);
            }
        }
        self.emit(
            "flow_end",
            serde_json::to_value(&record).unwrap_or(Value::Null),
        );
    }

    pub fn active_flows(&self) -> u32 {
        self.live
            .lock()
            .map(|live| live.len() as u32)
            .unwrap_or(0)
    }

    pub fn history(&self, limit: usize) -> Vec<FlowRecord> {
        let mut rows: Vec<FlowRecord> = self
            .history
            .lock()
            .map(|h| h.clone())
            .unwrap_or_default();
        rows.reverse();
        if rows.len() > limit {
            rows.truncate(limit);
        }
        rows
    }

    pub fn clear_history(&self) {
        if let Ok(mut history) = self.history.lock() {
            history.clear();
        }
        self.emit("cleared", json!({}));
    }

    pub fn stats(&self) -> Stats {
        self.stats
            .lock()
            .map(|s| s.clone())
            .unwrap_or_default()
    }

}

fn bump(list: &mut Vec<TopEntry>, key: String, keep: usize) {
    if let Some(entry) = list.iter_mut().find(|entry| entry.name == key) {
        entry.count += 1;
    } else {
        list.push(TopEntry { name: key, count: 1 });
    }
    list.sort_by(|a, b| b.count.cmp(&a.count));
    list.truncate(keep);
}

pub fn timestamp() -> String {
    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap_or_default();
    format!("{}.{:03}", now.as_secs(), now.subsec_millis())
}



