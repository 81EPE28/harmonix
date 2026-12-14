//! Ending login sessions' process trees, which the pidfiles cannot reach.
//!
//! Session processes leave the service's process group and call `setsid`, so neither groups
//! nor POSIX sessions find them all. elogind's per-session cgroups do.
//!
//! Linux only; a BSD port would use `procctl(2)` reaping here.

#[cfg(target_os = "linux")]
use std::fs;
#[cfg(target_os = "linux")]
use std::path::{Path, PathBuf};

/// The cgroup this process is in, which the sweep skips so it does not signal itself.
#[cfg(target_os = "linux")]
fn own_cgroup() -> Option<PathBuf> {
    let text = fs::read_to_string("/proc/self/cgroup").ok()?;
    // "0::/user.slice/..." - the path is everything after the second colon.
    let rel = text.lines().next()?.splitn(3, ':').nth(2)?.trim();
    Some(PathBuf::from(format!("/sys/fs/cgroup{rel}")))
}

#[cfg(target_os = "linux")]
fn session_cgroups() -> Vec<PathBuf> {
    let own = own_cgroup();
    let Ok(entries) = fs::read_dir("/sys/fs/cgroup") else {
        return Vec::new();
    };

    entries
        .flatten()
        .map(|e| e.path())
        .filter(|p| p.join("cgroup.procs").exists())
        .filter(|p| own.as_deref() != Some(p.as_path()))
        .collect()
}

/// The pids in one cgroup. `cgroup.procs` always stats as empty, so it must be read.
#[cfg(target_os = "linux")]
fn members(cgroup: &Path) -> Vec<i32> {
    let Ok(text) = fs::read_to_string(cgroup.join("cgroup.procs")) else {
        return Vec::new();
    };

    text.lines().filter_map(|l| l.trim().parse::<i32>().ok()).collect()
}

/// SIGTERM every session, so a compositor can release the display (`cgroup.kill` is SIGKILL
/// only). Skips this process and pid 1.
#[cfg(target_os = "linux")]
pub fn terminate_sessions() {
    let self_pid = std::process::id() as i32;

    for cgroup in session_cgroups() {
        for pid in members(&cgroup) {
            if pid == self_pid || pid == 1 {
                continue;
            }
            unsafe {
                libc::kill(pid, libc::SIGTERM);
            }
        }
    }
}

/// Whether any session still has a process in it.
#[cfg(target_os = "linux")]
pub fn sessions_pending() -> bool {
    let self_pid = std::process::id() as i32;

    session_cgroups()
        .iter()
        .any(|cg| members(cg).iter().any(|&p| p != self_pid && p != 1))
}

/// SIGKILL every session via `cgroup.kill`, which kills the subtree atomically.
#[cfg(target_os = "linux")]
pub fn kill_sessions() {
    for cgroup in session_cgroups() {
        let _ = fs::write(cgroup.join("cgroup.kill"), "1");
    }
}

#[cfg(not(target_os = "linux"))]
pub fn terminate_sessions() {}

#[cfg(not(target_os = "linux"))]
pub fn sessions_pending() -> bool {
    false
}

#[cfg(not(target_os = "linux"))]
pub fn kill_sessions() {}
