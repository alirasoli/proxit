use crate::daemon::Daemon;
use anyhow::{bail, Context, Result};
use serde_json::{json, Value};
use std::os::unix::fs::PermissionsExt;
use std::path::Path;
use std::sync::Arc;
use std::time::Duration;
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader, BufWriter};
use tokio::net::{UnixListener, UnixStream};

pub async fn probe(path: &str) -> bool {
    tokio::time::timeout(Duration::from_millis(400), UnixStream::connect(path))
        .await
        .map(|r| r.is_ok())
        .unwrap_or(false)
}

pub fn probe_sync(path: &str) -> bool {
    std::os::unix::net::UnixStream::connect(path).is_ok()
}

pub async fn bind(path: &str) -> Result<UnixListener> {
    if Path::new(path).exists() {
        if probe(path).await {
            bail!("proxit-core is already running on {path}");
        }
        let _ = std::fs::remove_file(path);
    }
    if let Some(parent) = Path::new(path).parent() {
        std::fs::create_dir_all(parent).ok();
    }
    let listener = UnixListener::bind(path).with_context(|| format!("binding {path}"))?;
    let permissions = std::fs::Permissions::from_mode(0o666);
    let _ = std::fs::set_permissions(path, permissions);
    Ok(listener)
}

pub async fn serve(listener: UnixListener, daemon: Arc<Daemon>) {
    loop {
        match listener.accept().await {
            Ok((stream, _)) => {
                let daemon = daemon.clone();
                tokio::spawn(async move {
                    if let Err(e) = handle(stream, daemon).await {
                        eprintln!("control connection ended: {e}");
                    }
                });
            }
            Err(e) => {
                eprintln!("control accept failed: {e}");
                tokio::time::sleep(Duration::from_millis(100)).await;
            }
        }
    }
}

async fn handle(stream: UnixStream, daemon: Arc<Daemon>) -> Result<()> {
    let (reader, writer) = stream.into_split();
    let mut lines = BufReader::new(reader).lines();
    let mut writer = BufWriter::new(writer);

    while let Some(line) = lines.next_line().await? {
        let line = line.trim().to_string();
        if line.is_empty() {
            continue;
        }
        let request: Value = match serde_json::from_str(&line) {
            Ok(value) => value,
            Err(e) => {
                write_json(&mut writer, json!({ "id": 0, "ok": false, "error": e.to_string() })).await?;
                continue;
            }
        };
        if request.get("method").and_then(|m| m.as_str()) == Some("subscribe") {
            let id = request.get("id").cloned().unwrap_or(json!(0));
            write_json(&mut writer, json!({ "id": id, "ok": true, "data": "subscribed" })).await?;
            let _ = writer.flush().await;
            subscribe(writer, daemon).await?;
            return Ok(());
        }
        let response = dispatch(&daemon, &request).await;
        write_json(&mut writer, response).await?;
        writer.flush().await?;
    }
    Ok(())
}

async fn subscribe(mut writer: BufWriter<tokio::net::unix::OwnedWriteHalf>, daemon: Arc<Daemon>) -> Result<()> {
    let mut events = daemon.shared.events.subscribe();
    let state = json!({
        "event": "state",
        "data": serde_json::to_value(daemon.snapshot()).unwrap_or_default()
    });
    write_json(&mut writer, state).await?;
    writer.flush().await?;
    loop {
        match events.recv().await {
            Ok(event) => {
                write_json(&mut writer, event).await?;
                writer.flush().await?;
            }
            Err(tokio::sync::broadcast::error::RecvError::Lagged(_)) => continue,
            Err(_) => break,
        }
    }
    Ok(())
}

async fn write_json(writer: &mut BufWriter<tokio::net::unix::OwnedWriteHalf>, value: Value) -> Result<()> {
    let mut text = serde_json::to_vec(&value)?;
    text.push(b'\n');
    writer.write_all(&text).await?;
    Ok(())
}

fn field<'a>(request: &'a Value, name: &str) -> Option<&'a Value> {
    request.get(name).or_else(|| request.get("params").and_then(|p| p.get(name)))
}

async fn dispatch(daemon: &Arc<Daemon>, request: &Value) -> Value {
    let id = request.get("id").cloned().unwrap_or(json!(0));
    let method = request.get("method").and_then(|m| m.as_str()).unwrap_or("");
    let result: Result<Value, String> = match method {
        "ping" => Ok(json!("pong")),
        "status" => Ok(serde_json::to_value(daemon.snapshot()).unwrap_or_default()),
        "get_config" => Ok(serde_json::to_value(daemon.shared.config()).unwrap_or_default()),
        "set_config" => {
            let Some(value) = field(request, "config") else {
                return failure(id, "missing config");
            };
            match serde_json::from_value::<crate::model::Config>(value.clone()) {
                Ok(config) => match config.validate() {
                    Ok(()) => match daemon.shared.set_config(config.clone()) {
                        Ok(()) => {
                            daemon
                                .shared
                                .emit("config", serde_json::to_value(&config).unwrap_or_default());
                            daemon.publish();
                            daemon.refresh_dns().await;
                            Ok(json!({ "saved": true }))
                        }
                        Err(e) => Err(e),
                    },
                    Err(e) => Err(e),
                },
                Err(e) => Err(format!("invalid config: {e}")),
            }
        }
        "enable" => match daemon.enable().await {
            Ok(()) => Ok(serde_json::to_value(daemon.snapshot()).unwrap_or_default()),
            Err(e) => Err(e),
        },
        "disable" => {
            let grace = field(request, "grace_ms")
                .and_then(|v| v.as_u64())
                .unwrap_or(60_000);
            daemon.disable_with_grace(grace).await;
            Ok(serde_json::to_value(daemon.snapshot()).unwrap_or_default())
        }
        "test_proxy" => {
            let name = field(request, "name").and_then(|v| v.as_str()).unwrap_or("");
            Ok(serde_json::to_value(daemon.test_proxy(name).await).unwrap_or_default())
        }
        "check" => {
            let app = field(request, "app").and_then(|v| v.as_str()).map(|s| s.to_string());
            let domain = field(request, "domain").and_then(|v| v.as_str()).map(|s| s.to_string());
            let port = field(request, "port").and_then(|v| v.as_u64()).map(|v| v as u16);
            Ok(serde_json::to_value(daemon.check(app, domain, port)).unwrap_or_default())
        }
        "history" => {
            let limit = field(request, "limit").and_then(|v| v.as_u64()).unwrap_or(200) as usize;
            let rows = daemon.shared.history(limit.min(1000));
            Ok(serde_json::to_value(rows).unwrap_or_default())
        }
        "clear_log" => {
            daemon.shared.clear_history();
            Ok(json!({ "cleared": true }))
        }
        "stats" => Ok(serde_json::to_value(daemon.stats()).unwrap_or_default()),
        other => Err(format!("unknown method {other}")),
    };
    match result {
        Ok(data) => json!({ "id": id, "ok": true, "data": data }),
        Err(error) => json!({ "id": id, "ok": false, "error": error }),
    }
}

fn failure(id: Value, error: &str) -> Value {
    json!({ "id": id, "ok": false, "error": error })
}
