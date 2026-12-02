use plist::Value;
use std::collections::HashMap;
use std::ffi::CStr;
use std::os::raw::{c_char, c_int};
use std::path::{Path, PathBuf};
use std::sync::{Mutex, OnceLock};

extern "C" {
    fn proxit_pid_for_port(
        port: c_int,
        proto: c_int,
        listening: c_int,
        path: *mut c_char,
        pathlen: c_int,
        uid: *mut c_int,
    ) -> c_int;
}

const IPPROTO_TCP: c_int = 6;
const IPPROTO_UDP: c_int = 17;
const PATH_MAX: usize = 4096;

#[derive(Clone, Debug, Default)]
pub struct Owner {
    pub pid: i32,
    pub path: String,
    pub bundle_id: Option<String>,
    pub name: Option<String>,
}

#[derive(Clone)]
struct AppInfo {
    bundle_id: Option<String>,
    name: Option<String>,
}

static APP_CACHE: OnceLock<Mutex<HashMap<String, Option<AppInfo>>>> = OnceLock::new();

fn app_cache() -> &'static Mutex<HashMap<String, Option<AppInfo>>> {
    APP_CACHE.get_or_init(|| Mutex::new(HashMap::new()))
}

pub fn lookup_tcp(local_port: u16) -> Option<Owner> {
    lookup(local_port, IPPROTO_TCP, false)
}

pub fn lookup_udp(local_port: u16) -> Option<Owner> {
    lookup(local_port, IPPROTO_UDP, false)
}

pub fn pid_listening_on(port: u16) -> Option<i32> {
    let mut path = vec![0u8; PATH_MAX];
    let mut uid: c_int = -1;
    let pid = unsafe {
        proxit_pid_for_port(
            port as c_int,
            IPPROTO_TCP,
            1,
            path.as_mut_ptr() as *mut c_char,
            PATH_MAX as c_int,
            &mut uid,
        )
    };
    if pid > 0 {
        Some(pid)
    } else {
        None
    }
}

fn lookup(port: u16, proto: c_int, listening: bool) -> Option<Owner> {
    let mut path = vec![0u8; PATH_MAX];
    let mut uid: c_int = -1;
    let pid = unsafe {
        proxit_pid_for_port(
            port as c_int,
            proto,
            if listening { 1 } else { 0 },
            path.as_mut_ptr() as *mut c_char,
            PATH_MAX as c_int,
            &mut uid,
        )
    };
    if pid <= 0 {
        return None;
    }
    let path = unsafe { CStr::from_ptr(path.as_ptr() as *const c_char) }
        .to_string_lossy()
        .into_owned();
    let info = app_info(&path);
    Some(Owner {
        pid,
        bundle_id: info.as_ref().and_then(|i| i.bundle_id.clone()),
        name: info.as_ref().and_then(|i| i.name.clone()),
        path,
    })
}

fn app_info(path: &str) -> Option<AppInfo> {
    if path.is_empty() {
        return None;
    }
    let key = path.to_string();
    if let Ok(cache) = app_cache().lock() {
        if let Some(hit) = cache.get(&key) {
            return hit.clone();
        }
    }
    let info = read_app_info(path);
    if let Ok(mut cache) = app_cache().lock() {
        if cache.len() > 2048 {
            cache.clear();
        }
        cache.insert(key, info.clone());
    }
    info
}

fn read_app_info(path: &str) -> Option<AppInfo> {
    let bundle = bundle_root(Path::new(path))?;
    let plist_path = bundle.join("Contents/Info.plist");
    let value = Value::from_file(&plist_path).ok()?;
    let dict = value.as_dictionary()?;
    let bundle_id = dict
        .get("CFBundleIdentifier")
        .and_then(|v| v.as_string())
        .map(|s| s.to_string());
    let name = dict
        .get("CFBundleDisplayName")
        .and_then(|v| v.as_string())
        .or_else(|| dict.get("CFBundleName").and_then(|v| v.as_string()))
        .map(|s| s.to_string())
        .or_else(|| {
            bundle
                .file_stem()
                .map(|s| s.to_string_lossy().into_owned())
        });
    Some(AppInfo { bundle_id, name })
}

fn bundle_root(path: &Path) -> Option<PathBuf> {
    for ancestor in path.ancestors() {
        if ancestor
            .extension()
            .map(|ext| ext.eq_ignore_ascii_case("app"))
            .unwrap_or(false)
        {
            return Some(ancestor.to_path_buf());
        }
    }
    None
}

pub fn file_name(path: &str) -> Option<String> {
    Path::new(path)
        .file_name()
        .map(|s| s.to_string_lossy().into_owned())
}
