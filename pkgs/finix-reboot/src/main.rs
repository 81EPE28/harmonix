//! `finix-reboot reboot|poweroff|halt`: sync, then reboot(2). Does not return.
//!
//! The last step of a minimal PID 1's shutdown, after the service manager has stopped. halt is
//! poweroff.
//!
//! `sync` only, no unmount: unmounting hung on swap-backed filesystems and failed with no
//! console left to report it. Unclean filesystems are only cosmetic (vfat's dirty bit).

use std::process::ExitCode;

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();

    let cmd = match args.as_slice() {
        [a] if a == "reboot" => libc::RB_AUTOBOOT,
        [a] if a == "poweroff" || a == "halt" => libc::RB_POWER_OFF,
        _ => {
            eprintln!("usage: finix-reboot reboot|poweroff|halt");
            return ExitCode::from(2);
        }
    };

    unsafe {
        libc::sync();
        libc::reboot(cmd);
    }

    eprintln!(
        "finix-reboot: reboot(2) returned, which means it failed: {}",
        std::io::Error::last_os_error()
    );
    ExitCode::from(1)
}
