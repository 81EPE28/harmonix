//! Supervision for thin inits (sinit, nxinit), which only run one child and answer signals.
//!
//!   `init`        the long-running child. Launches every job, then reaps.
//!   `job`         one unit: wait on requires, latch, supervise.
//!   `shutdown`    the signal's answer: stop everything, then reboot(2) or poweroff.
//!   `list`        which generation each running unit was launched from, for `switch`.
//!   `activate`    start the units named on stdin.
//!   `deactivate`  stop the units named on stdin.
//!   `status`      what `ctl status` prints.
//!
//! There is no daemon: each subcommand reads the latch directory (`latch.rs`) and the
//! manifest, so `activate` can start a unit at any time.

mod cgroup;
mod init;
mod job;
mod latch;
mod manifest;
mod proc;
mod shutdown;
mod syslog;
mod switch;

use manifest::Manifest;
use std::process::ExitCode;

fn usage() -> ExitCode {
    eprintln!(
        "usage: finix-rc <subcommand> MANIFEST [ARG]

  init         MANIFEST          start every unit, then reap. Does not return.
  job          MANIFEST UNIT     run one unit: wait, latch, supervise.
  shutdown     MANIFEST ACTION   stop, then reboot or poweroff.
  stop         MANIFEST          stop every unit, run the shutdown units, and return.
  reboot       ACTION            sync, then reboot or poweroff. Takes no manifest.
  list         MANIFEST          unit<TAB>fingerprint, for switch.
  activate     MANIFEST          start the units named on stdin.
  deactivate   MANIFEST          stop the units named on stdin.
  status       MANIFEST          unit<TAB>running|done|stopped."
    );
    ExitCode::from(2)
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();

    // the only subcommand without a manifest: PID 1 runs it after the supervisor has stopped
    if let [subcommand, action] = args.as_slice() {
        if subcommand == "reboot" {
            return match shutdown::Action::parse(action) {
                Some(action) => shutdown::reboot(action),
                None => {
                    eprintln!("finix-rc reboot: unknown action '{action}' - expected reboot, poweroff or halt");
                    usage()
                }
            };
        }
    }

    let (subcommand, manifest_path, rest) = match args.as_slice() {
        [subcommand, manifest_path, rest @ ..] => (subcommand.as_str(), manifest_path, rest),
        _ => return usage(),
    };

    let manifest = match Manifest::load(manifest_path) {
        Ok(manifest) => manifest,
        Err(e) => {
            eprintln!("finix-rc: {e}");
            return ExitCode::from(1);
        }
    };

    match (subcommand, rest) {
        ("init", []) => init::run(&manifest, manifest_path),
        ("job", [unit]) => job::run(&manifest, unit),

        // parsed once and carried as a value to the syscall
        ("shutdown", [action]) => match shutdown::Action::parse(action) {
            Some(action) => shutdown::run(&manifest, action),
            None => {
                eprintln!("finix-rc shutdown: unknown action '{action}' - expected reboot, poweroff or halt");
                usage()
            }
        },

        ("stop", []) => shutdown::stop(&manifest),

        ("list", []) => switch::list(&manifest),
        ("activate", []) => switch::activate(&manifest, manifest_path),
        ("deactivate", []) => switch::deactivate(&manifest),
        ("status", []) => switch::status(&manifest),

        _ => usage(),
    }
}
