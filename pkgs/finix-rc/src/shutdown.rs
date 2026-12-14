//! The way down: what a thin init runs on a shutdown signal, with reboot or poweroff as its
//! argument.

use crate::cgroup;
use crate::latch::Latches;
use crate::manifest::Manifest;
use crate::proc;
use std::process::{Command, ExitCode};
use std::time::Duration;

/// What the machine was asked to do, parsed once from the argument.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Action {
    Reboot,
    /// halt is poweroff on the thin backends
    Poweroff,
}

impl Action {
    pub fn parse(s: &str) -> Option<Self> {
        match s {
            "reboot" => Some(Action::Reboot),
            "poweroff" | "halt" => Some(Action::Poweroff),
            _ => None,
        }
    }
}

/// Stopping is TERM, then KILL after a fixed grace period.
const GRACE: Duration = Duration::from_secs(5);
const POLL: Duration = Duration::from_millis(100);

/// `stop`, then `reboot`.
pub fn run(manifest: &Manifest, action: Action) -> ExitCode {
    stop(manifest);
    reboot(action)
}

/// Stop every unit and the login sessions, then run the shutdown units. Returns, leaving the
/// machine up: this is what a PID 1 hosting finix-rc runs before it reboots.
pub fn stop(manifest: &Manifest) -> ExitCode {
    let latches = Latches::new(&manifest.latch_dir);

    terminate(&latches);
    cgroup::terminate_sessions();
    await_quiet(&latches);
    kill(&latches);
    cgroup::kill_sessions();

    run_shutdown_side(manifest);

    ExitCode::SUCCESS
}

/// Sync, then reboot(2). Does not return.
///
/// `sync` only, no unmount: unmounting hung on swap-backed filesystems and failed with no
/// console left to report it. Unclean filesystems are only cosmetic (vfat's dirty bit).
pub fn reboot(action: Action) -> ExitCode {
    unsafe {
        libc::sync();
    }

    enter(action)
}

/// Write the stop file before signalling, so the supervise loop exits (removing the pidfile)
/// rather than restarting.
fn terminate(latches: &Latches) {
    for unit in latches.with_suffix(".pid") {
        let _ = std::fs::write(latches.stop(&unit), "");
        if let Some(pid) = latches.read_pid(&unit) {
            proc::kill_group(pid, libc::SIGTERM);
        }
    }
}

/// Wait until the units' pidfiles and the session cgroups are gone, up to the grace period.
/// Usually about 0.1s.
fn await_quiet(latches: &Latches) {
    let deadline = std::time::Instant::now() + GRACE;

    while std::time::Instant::now() < deadline {
        let pending = !latches.with_suffix(".pid").is_empty() || cgroup::sessions_pending();
        if !pending {
            return;
        }
        proc::sleep(POLL);
    }
}

fn kill(latches: &Latches) {
    for unit in latches.with_suffix(".pid") {
        if let Some(pid) = latches.read_pid(&unit) {
            proc::kill_group(pid, libc::SIGKILL);
        }
    }
}

/// The shutdown units, already one script in dependency order (providers/services/shutdown.nix).
fn run_shutdown_side(manifest: &Manifest) {
    let Some(command) = &manifest.shutdown_command else {
        return;
    };

    let _ = Command::new(&manifest.shell).arg("-c").arg(command).status();
}

/// reboot(2) directly. Does not return; if it does, the call failed.
fn enter(action: Action) -> ExitCode {
    let cmd = match action {
        Action::Reboot => libc::RB_AUTOBOOT,
        Action::Poweroff => libc::RB_POWER_OFF,
    };

    unsafe {
        libc::reboot(cmd);
    }

    eprintln!(
        "finix-rc shutdown: reboot(2) for {action:?} returned, which means it failed: {}",
        std::io::Error::last_os_error()
    );
    ExitCode::from(1)
}
