use crate::dns::Resolver;
use crate::model::ProxySpec;
use anyhow::{bail, Context, Result};
use std::net::{IpAddr, SocketAddr};
use std::sync::Arc;
use std::time::Duration;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpStream;

pub async fn connect(
    spec: &ProxySpec,
    resolver: &Arc<Resolver>,
    target: SocketAddr,
) -> Result<TcpStream> {
    let proxy_ip = resolver
        .resolve_host(&spec.host)
        .await
        .ok_or_else(|| anyhow::anyhow!("cannot resolve proxy host {}", spec.host))?;
    let proxy_addr = SocketAddr::new(proxy_ip, spec.port);
    let mut stream = tokio::time::timeout(Duration::from_secs(6), TcpStream::connect(proxy_addr))
        .await
        .map_err(|_| anyhow::anyhow!("proxy connection timed out"))?
        .with_context(|| format!("connecting to proxy {proxy_addr}"))?;
    stream.set_nodelay(true).ok();

    if spec.username.is_some() {
        stream.write_all(&[5, 2, 0x00, 0x02]).await?;
    } else {
        stream.write_all(&[5, 1, 0x00]).await?;
    }
    let mut reply = [0u8; 2];
    stream.read_exact(&mut reply).await?;
    if reply[0] != 5 {
        bail!("proxy is not a SOCKS5 server");
    }
    match reply[1] {
        0x00 => {}
        0x02 => {
            let user = spec.username.clone().unwrap_or_default();
            let pass = spec.password.clone().unwrap_or_default();
            let mut auth = vec![1, user.len() as u8];
            auth.extend_from_slice(user.as_bytes());
            auth.push(pass.len() as u8);
            auth.extend_from_slice(pass.as_bytes());
            stream.write_all(&auth).await?;
            stream.read_exact(&mut reply).await?;
            if reply[1] != 0 {
                bail!("proxy authentication failed");
            }
        }
        0xff => bail!("proxy rejected all authentication methods"),
        method => bail!("proxy selected unsupported auth method {method:#x}"),
    }

    let mut request = vec![5, 1, 0];
    match target.ip() {
        IpAddr::V4(v4) => {
            request.push(1);
            request.extend_from_slice(&v4.octets());
        }
        IpAddr::V6(v6) => {
            request.push(4);
            request.extend_from_slice(&v6.octets());
        }
    }
    request.extend_from_slice(&target.port().to_be_bytes());
    stream.write_all(&request).await?;

    let mut head = [0u8; 4];
    stream.read_exact(&mut head).await?;
    if head[0] != 5 {
        bail!("bad SOCKS5 reply");
    }
    if head[1] != 0 {
        bail!("SOCKS5 CONNECT failed: {}", reply_text(head[1]));
    }
    let skip = match head[3] {
        1 => 4,
        4 => 16,
        3 => {
            let mut len = [0u8; 1];
            stream.read_exact(&mut len).await?;
            len[0] as usize
        }
        atyp => bail!("bad reply address type {atyp}"),
    };
    let mut rest = vec![0u8; skip + 2];
    stream.read_exact(&mut rest).await?;
    Ok(stream)
}

fn reply_text(code: u8) -> &'static str {
    match code {
        1 => "general failure",
        2 => "connection not allowed",
        3 => "network unreachable",
        4 => "host unreachable",
        5 => "connection refused",
        6 => "TTL expired",
        7 => "command not supported",
        8 => "address type not supported",
        _ => "unknown error",
    }
}

