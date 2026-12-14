//! Process primitives: `setsid`, `kill` and `sleep` as syscalls rather than forks.

use std::io;
use std::os::unix::process::CommandExt;
use std::process::{Child, Command, Stdio};
use std::time::Duration;

/// Each service becomes its own session and process group before exec, so it may take a
/// controlling terminal and `kill(-pgid)` stops only that unit.
///
/// # Safety
///
/// The closure runs between fork and exec, where only async-signal-safe calls are allowed.
/// `setsid(2)` is one.
pub fn in_new_session(cmd: &mut Command) -> &mut Command {
    unsafe {
        cmd.pre_exec(|| {
            if libc::setsid() < 0 {
                return Err(io::Error::last_os_error());
            }
            Ok(())
        });
    }
    cmd
}

/// Detached: its own session, with none of our streams.
pub fn spawn_detached(cmd: &mut Command) -> io::Result<Child> {
    in_new_session(cmd)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
}

/// `kill(-pgid, sig)`, which reaches anything the service forked. Errors are ignored: the group
/// is usually already gone.
pub fn kill_group(pgid: i32, signal: i32) {
    unsafe {
        libc::kill(-pgid, signal);
    }
}

/// Whether anything is left in the group (`kill(pgid, 0)`).
pub fn group_alive(pgid: i32) -> bool {
    unsafe { libc::kill(-pgid, 0) == 0 }
}

pub fn sleep(d: Duration) {
    std::thread::sleep(d);
}

/// Reap whatever has exited, blocking until something does. `Ok(false)`: no children left.
pub fn reap_one() -> bool {
    let mut status: libc::c_int = 0;
    unsafe { libc::wait(&mut status) > 0 }
}
