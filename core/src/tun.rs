use anyhow::{bail, Context, Result};
use std::ffi::CStr;
use std::io;
use std::os::raw::{c_char, c_int, c_void};
use std::process::Command;

const AF_SYSTEM: c_int = 32;
const AF_SYS_CONTROL: u16 = 2;
const SYSPROTO_CONTROL: c_int = 2;
const UTUN_OPT_IFNAME: c_int = 2;
const CTLIOCGINFO: libc::c_ulong = 0xc064_4e03;

#[repr(C)]
struct CtlInfo {
    ctl_id: u32,
    ctl_name: [c_char; 96],
}

#[repr(C)]
struct SockaddrCtl {
    sc_len: u8,
    sc_family: u8,
    ss_sysaddr: u16,
    sc_id: u32,
    sc_unit: u32,
    sc_reserved: [u32; 5],
}

pub struct Tun {
    fd: c_int,
    pub name: String,
}

impl Tun {
    pub fn create() -> Result<Tun> {
        unsafe {
            let fd = libc::socket(AF_SYSTEM, libc::SOCK_DGRAM, SYSPROTO_CONTROL);
            if fd < 0 {
                bail!("socket(AF_SYSTEM): {}", io::Error::last_os_error());
            }
            let mut info = CtlInfo {
                ctl_id: 0,
                ctl_name: [0; 96],
            };
            for (i, byte) in b"com.apple.net.utun_control".iter().enumerate() {
                info.ctl_name[i] = *byte as c_char;
            }
            if libc::ioctl(fd, CTLIOCGINFO, &mut info as *mut CtlInfo) < 0 {
                let err = io::Error::last_os_error();
                libc::close(fd);
                bail!("ioctl(CTLIOCGINFO): {err}");
            }
            let addr = SockaddrCtl {
                sc_len: std::mem::size_of::<SockaddrCtl>() as u8,
                sc_family: AF_SYSTEM as u8,
                ss_sysaddr: AF_SYS_CONTROL,
                sc_id: info.ctl_id,
                sc_unit: 0,
                sc_reserved: [0; 5],
            };
            if libc::connect(
                fd,
                &addr as *const SockaddrCtl as *const libc::sockaddr,
                std::mem::size_of::<SockaddrCtl>() as libc::socklen_t,
            ) < 0
            {
                let err = io::Error::last_os_error();
                libc::close(fd);
                bail!("connect(utun): {err} (root required)");
            }
            let mut name = [0i8; 64];
            let mut len = name.len() as libc::socklen_t;
            if libc::getsockopt(
                fd,
                SYSPROTO_CONTROL,
                UTUN_OPT_IFNAME,
                name.as_mut_ptr() as *mut c_void,
                &mut len,
            ) < 0
            {
                let err = io::Error::last_os_error();
                libc::close(fd);
                bail!("getsockopt(UTUN_OPT_IFNAME): {err}");
            }
            let name = CStr::from_ptr(name.as_ptr()).to_string_lossy().into_owned();
            let flags = libc::fcntl(fd, libc::F_GETFL, 0);
            libc::fcntl(fd, libc::F_SETFL, flags | libc::O_NONBLOCK);
            libc::fcntl(fd, libc::F_SETFD, libc::FD_CLOEXEC);
            Ok(Tun { fd, name })
        }
    }

    pub fn read_packet(&self, buf: &mut [u8]) -> io::Result<Option<usize>> {
        let mut storage = vec![0u8; buf.len() + 4];
        let n = unsafe {
            libc::read(
                self.fd,
                storage.as_mut_ptr() as *mut c_void,
                storage.len() as libc::size_t,
            )
        };
        if n < 0 {
            let err = io::Error::last_os_error();
            return match err.kind() {
                io::ErrorKind::WouldBlock => Ok(None),
                _ => Err(err),
            };
        }
        if n <= 4 {
            return Ok(None);
        }
        let len = n as usize - 4;
        buf[..len].copy_from_slice(&storage[4..4 + len]);
        Ok(Some(len))
    }

    pub fn write_packet(&self, packet: &[u8]) -> io::Result<usize> {
        let mut out = Vec::with_capacity(packet.len() + 4);
        let family: u32 = match packet.first().map(|b| b >> 4) {
            Some(6) => libc::AF_INET6 as u32,
            _ => libc::AF_INET as u32,
        };
        out.extend_from_slice(&family.to_be_bytes());
        out.extend_from_slice(packet);
        let n = unsafe {
            libc::write(
                self.fd,
                out.as_ptr() as *const c_void,
                out.len() as libc::size_t,
            )
        };
        if n < 0 {
            return Err(io::Error::last_os_error());
        }
        Ok((n as usize).saturating_sub(4))
    }
}

impl Drop for Tun {
    fn drop(&mut self) {
        unsafe {
            libc::close(self.fd);
        }
    }
}

pub fn configure(name: &str) -> Result<()> {
    run(&[
        name,
        "inet",
        "198.18.0.1",
        "198.18.0.1",
        "netmask",
        "255.255.255.255",
        "mtu",
        "1500",
        "up",
    ])?;
    let _ = run(&[name, "inet6", "fd00:64::1", "prefixlen", "64", "up"]);
    Ok(())
}

pub fn destroy(name: &str) {
    let _ = Command::new("/sbin/ifconfig")
        .args([name, "destroy"])
        .output();
}

fn run(args: &[&str]) -> Result<()> {
    let out = Command::new("/sbin/ifconfig")
        .args(args)
        .output()
        .context("running ifconfig")?;
    if !out.status.success() {
        bail!(
            "ifconfig {:?}: {}",
            args,
            String::from_utf8_lossy(&out.stderr).trim()
        );
    }
    Ok(())
}
