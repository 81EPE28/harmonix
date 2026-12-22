//! Process primitives: `setsid`, `kill`, `sleep` and pipes as syscalls rather than forks.

use std::io::{self, Read};
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd};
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

/// A pipe, both ends close-on-exec: `(read, write)`.
pub fn pipe() -> io::Result<(OwnedFd, OwnedFd)> {
    let mut fds = [0 as libc::c_int; 2];
    if unsafe { libc::pipe2(fds.as_mut_ptr(), libc::O_CLOEXEC) } < 0 {
        return Err(io::Error::last_os_error());
    }
    Ok(unsafe { (OwnedFd::from_raw_fd(fds[0]), OwnedFd::from_raw_fd(fds[1])) })
}

/// Give the child `fd` as descriptor `target`, open across exec.
///
/// # Safety
///
/// `dup2(2)` and `fcntl(2)` are async-signal-safe.
pub fn pass_fd(cmd: &mut Command, fd: &OwnedFd, target: i32) {
    let raw = fd.as_raw_fd();
    unsafe {
        cmd.pre_exec(move || {
            // dup2 onto itself keeps close-on-exec, so clear it instead
            let ok = if raw == target {
                libc::fcntl(raw, libc::F_SETFD, 0) >= 0
            } else {
                libc::dup2(raw, target) >= 0
            };
            if ok {
                Ok(())
            } else {
                Err(io::Error::last_os_error())
            }
        });
    }
}

/// Whether a newline arrives before end of file.
pub fn read_line(fd: OwnedFd) -> bool {
    let mut file = std::fs::File::from(fd);
    let mut byte = [0u8; 1];
    loop {
        match file.read(&mut byte) {
            Ok(0) => return false,
            Ok(_) if byte[0] == b'\n' => return true,
            Ok(_) => {}
            Err(e) if e.kind() == io::ErrorKind::Interrupted => {}
            Err(_) => return false,
        }
    }
}
