//! finix-init under FreeBSD.
//!
//! The kernel does more of the preamble itself here than Linux does. It mounts `/` from
//! `vfs.root.mountfrom` and devfs on `/dev` before it execs anything, and there is no /proc to
//! read parameters out of. The loader's environment takes the command line's place: `kenv(2)`
//! reads it, and `init_path` there is what the kernel tried to exec.

use std::ffi::{CStr, CString};

use std::path::Path;
use std::time::{Duration, Instant};

use crate::Root;

/// The loader variable naming the init. It is a colon-separated list the kernel tries in order,
/// so `param` hands back only the first entry for it: that is the one a finix loader.conf names.
pub const INIT_PARAM: &str = "init_path";

/// Nothing: the loader's environment is readable from the first instruction.
pub fn early() {}

/// A variable from the loader's environment, which is where `finix_system` and `init_path` are.
/// A loader.conf line `finix_system="/nix/store/...-system"` puts the toplevel there.
pub fn param(name: &str) -> Option<String> {
    let cname = CString::new(name).ok()?;
    let mut buf = vec![0 as libc::c_char; libc::KENV_MVALLEN as usize + 1];
    // SAFETY: `cname` is NUL-terminated and `buf` is as long as the length passed with it
    let n = unsafe {
        libc::kenv(
            libc::KENV_GET,
            cname.as_ptr(),
            buf.as_mut_ptr(),
            buf.len() as libc::c_int,
        )
    };
    if n < 0 {
        return None;
    }
    // SAFETY: the kernel NUL-terminates what it copied out, within the length it was given
    let value = unsafe { CStr::from_ptr(buf.as_ptr()) }
        .to_string_lossy()
        .into_owned();
    if name == INIT_PARAM {
        return value.split(':').next().map(str::to_string);
    }
    Some(value)
}

/// One filesystem, through nmount(2).
///
/// nmount takes the mount as name/value pairs rather than mount(2)'s flags-and-data split, and the
/// kernel interprets the generic options - `ro`, `nosuid`, `noexec`, `noatime` - itself, the same
/// way it interprets `fstype` and `fspath`. So most of a fstab option list can go over as written.
/// What cannot is what Linux means and FreeBSD has no word for: a filesystem refuses an option it
/// does not know, so `nodev` would fail the mount of /run rather than be ignored.
///
/// `errmsg` is the kernel's own explanation of a refusal, which is usually better than the errno.
pub fn mount(source: &str, target: &str, fstype: &str, options: &[String]) -> Result<(), String> {
    let mut pairs: Vec<(CString, Option<CString>)> = Vec::new();
    let mut push = |k: &str, v: Option<&str>| -> Result<(), String> {
        let k = CString::new(k).map_err(|e| e.to_string())?;
        let v = v.map(CString::new).transpose().map_err(|e| e.to_string())?;
        pairs.push((k, v));
        Ok(())
    };

    push("fstype", Some(fstype))?;
    push("fspath", Some(target))?;
    push("from", Some(source))?;

    for opt in options {
        match opt.as_str() {
            // fstab's word for nothing, and the absences of their opposites
            "defaults" | "rw" | "atime" | "suid" | "dev" | "exec" | "async" => {}

            // Linux's alone: devices are devfs's business here, and atime has no finer settings
            "nodev" | "relatime" | "strictatime" | "nodiratime" | "dirsync" | "silent" => {}

            other => match other.split_once('=') {
                Some((k, v)) => push(k, Some(v))?,
                None => push(other, None)?,
            },
        }
    }

    let mut errmsg = vec![0u8; 255];
    let mut iov: Vec<libc::iovec> = Vec::with_capacity(pairs.len() * 2 + 2);
    for (k, v) in &pairs {
        iov.push(libc::iovec {
            iov_base: k.as_ptr() as *mut _,
            iov_len: k.as_bytes_with_nul().len(),
        });
        iov.push(match v {
            Some(v) => libc::iovec {
                iov_base: v.as_ptr() as *mut _,
                iov_len: v.as_bytes_with_nul().len(),
            },
            None => libc::iovec {
                iov_base: std::ptr::null_mut(),
                iov_len: 0,
            },
        });
    }
    iov.push(libc::iovec {
        iov_base: c"errmsg".as_ptr() as *mut _,
        iov_len: c"errmsg".to_bytes_with_nul().len(),
    });
    iov.push(libc::iovec {
        iov_base: errmsg.as_mut_ptr() as *mut _,
        iov_len: errmsg.len(),
    });

    // SAFETY: every iovec points into `pairs` or `errmsg`, both alive until this returns
    if unsafe { libc::nmount(iov.as_mut_ptr(), iov.len() as libc::c_uint, 0) } == 0 {
        return Ok(());
    }
    let err = std::io::Error::last_os_error();
    let msg = CStr::from_bytes_until_nul(&errmsg)
        .map(|m| m.to_string_lossy().into_owned())
        .unwrap_or_default();
    Err(if msg.is_empty() {
        err.to_string()
    } else {
        format!("{err}: {msg}")
    })
}

/// `PARTUUID=` to a node, through GEOM's own labels rather than by reading partition tables.
///
/// GEOM publishes every GPT partition as /dev/gptid/<uuid> as it tastes the disk, so the work
/// partuuid.rs does on Linux is already done - provided `kern.geom.label.gptid.enable` is on,
/// which is the kernel's default and which the installer's loader.conf turns off. Waited for,
/// for the same reason as on Linux: nothing has waited for any disk but the root's.
pub fn resolve_device(device: &str) -> Result<String, String> {
    let Some(uuid) = device.strip_prefix("PARTUUID=") else {
        return Ok(device.to_string());
    };
    let node = format!("/dev/gptid/{}", uuid.to_ascii_lowercase());

    let deadline = Instant::now() + Duration::from_secs(10);
    loop {
        if Path::new(&node).exists() {
            return Ok(node);
        }
        if Instant::now() >= deadline {
            return Err(format!(
                "{node} did not appear after 10 seconds - is kern.geom.label.gptid.enable off?"
            ));
        }
        std::thread::sleep(Duration::from_millis(100));
    }
}

/// The declared `/`, which FreeBSD cannot be turned into from here.
///
/// There is no pivot_root. The way to replace the root under a running init is `reboot -r`, which
/// re-execs init on the new root from scratch, so it belongs to whatever builds that root
/// rather than to this. So a tmpfs `/` is reported rather than half-attempted, and the boot carries
/// on on the root the kernel mounted, which is a working system with a persistent `/`.
pub fn adopt_root(root: Option<&Root>) {
    let Some(root) = root else { return };
    if fstype_of("/").as_deref() == Some(root.fs_type.as_str()) {
        return;
    }
    say!(
        "/ is declared {} but is {}; FreeBSD has no pivot_root, so this boot keeps the root the kernel mounted",
        root.fs_type,
        fstype_of("/").unwrap_or_else(|| "unknown".into())
    );
}

fn fstype_of(path: &str) -> Option<String> {
    let cpath = CString::new(path).ok()?;
    let mut st: libc::statfs = unsafe { std::mem::zeroed() };
    // SAFETY: `cpath` is NUL-terminated and `st` is a statfs the call fills in
    if unsafe { libc::statfs(cpath.as_ptr(), &mut st) } != 0 {
        return None;
    }
    // SAFETY: f_fstypename is NUL-terminated within its 16 bytes
    Some(
        unsafe { CStr::from_ptr(st.f_fstypename.as_ptr()) }
            .to_string_lossy()
            .into_owned(),
    )
}
