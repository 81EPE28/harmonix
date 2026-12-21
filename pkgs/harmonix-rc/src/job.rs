//! One unit's whole life, as one process.
//!
//! Every job starts at once, waits for its dependencies' latches, runs, and latches. There is
//! no scheduler: the ordering is the waiting. `switch.activate` starts a unit by running a job.

use crate::latch::Latches;
use crate::manifest::{Kind, Manifest, Unit};
use crate::proc;
use std::io;
use std::os::fd::{AsFd, OwnedFd};
use std::process::{Child, Command, ExitCode, Stdio};
use std::sync::OnceLock;
use std::time::Duration;

/// The write end of the unit's logger, if it has one. Started once per job, so a service's
/// logger outlives its respawns.
static LOG: OnceLock<Option<OwnedFd>> = OnceLock::new();

/// Start the unit's logger, if it has one. Its stdin becomes every command's stdout and stderr.
fn start_logger(name: &str, unit: &Unit) {
    let log = unit.log_command.as_ref().and_then(|argv| {
        match Command::new(&argv[0]).args(&argv[1..]).stdin(Stdio::piped()).spawn() {
            Ok(mut child) => child.stdin.take().map(OwnedFd::from),
            Err(e) => {
                eprintln!("harmonix-rc job {name}: could not start its logger {}: {e}", argv[0]);
                None
            }
        }
    });
    let _ = LOG.set(log);
}

/// Spawn with stdout and stderr, merged, sent to the unit's logger. Without one they are the
/// job's own.
fn spawn_logged(cmd: &mut Command) -> io::Result<Child> {
    if let Some(Some(log)) = LOG.get() {
        let fd = log.as_fd().try_clone_to_owned()?;
        cmd.stdout(Stdio::from(fd.try_clone()?)).stderr(Stdio::from(fd));
    }
    cmd.spawn()
}

/// The backoff `harmonix-wait` uses: fast first retries, capped so a missing latch does not spin.
const FIRST_DELAY: Duration = Duration::from_millis(1);
const MAX_DELAY: Duration = Duration::from_millis(20);

/// A service that stops on its own is restarted after this. A fixed backoff, not crash-loop
/// detection.
const RESPAWN_BACKOFF: Duration = Duration::from_secs(1);

/// The descriptor an s6-ready daemon writes its newline to.
const NOTIFY_FD: i32 = 3;

pub fn run(manifest: &Manifest, name: &str) -> ExitCode {
    let Some(unit) = manifest.units.get(name) else {
        eprintln!("harmonix-rc job: no unit named {name} in this generation");
        return ExitCode::from(1);
    };

    let latches = Latches::new(&manifest.latch_dir);
    if let Err(e) = latches.ensure() {
        eprintln!("harmonix-rc job {name}: {}: {e}", manifest.latch_dir);
        return ExitCode::from(1);
    }

    // written before waiting, so `switch.list` reports a unit blocked on dependencies as this
    // generation's instead of starting it again
    if let Err(e) = latches.write_fingerprint(name, &unit.fingerprint) {
        eprintln!("harmonix-rc job {name}: writing fingerprint: {e}");
        return ExitCode::from(1);
    }

    wait_for_requires(&latches, unit);

    // only now: a logger opens its directory when it starts, and a required unit may be what
    // mounts it (preservation, on a machine without an initrd)
    start_logger(name, unit);
    apply_environment(unit);

    match unit.kind {
        Kind::Oneshot => oneshot(&latches, manifest, name, unit),
        Kind::Service => service(&latches, manifest, name, unit),
    }
}

/// Block until every dependency has latched, polling as `harmonix-wait` does.
fn wait_for_requires(latches: &Latches, unit: &Unit) {
    for dep in &unit.requires {
        let path = latches.ready(dep);
        let mut delay = FIRST_DELAY;
        while !Latches::exists(&path) {
            proc::sleep(delay);
            delay = (delay * 2).min(MAX_DELAY);
        }
    }
}

/// Apply `PATH` and the unit's environment to this process, so everything it spawns inherits
/// them. Called before any thread starts, which makes `set_var` safe.
fn apply_environment(unit: &Unit) {
    if !unit.path.is_empty() {
        let existing = std::env::var("PATH").unwrap_or_default();
        let prefix = unit.path.join(":");
        std::env::set_var(
            "PATH",
            if existing.is_empty() {
                prefix
            } else {
                format!("{prefix}:{existing}")
            },
        );
    }

    for (k, v) in &unit.environment {
        std::env::set_var(k, v);
    }
}

/// The command line, run by a shell: the contract allows arguments and shell syntax.
fn command_argv(manifest: &Manifest, unit: &Unit, command: &str) -> Command {
    let mut cmd;

    // `chpst -u` sets the primary and supplementary groups from the user databases. shutdown.nix
    // uses `setpriv --reuid`, which does not set the primary group.
    if let Some(user) = &unit.user {
        let spec = match &unit.group {
            Some(group) => format!("{user}:{group}"),
            None => user.clone(),
        };
        cmd = Command::new(&manifest.chpst);
        cmd.arg("-u").arg(spec).arg(&manifest.shell);
    } else {
        cmd = Command::new(&manifest.shell);
    }

    cmd.arg("-c").arg(command);
    cmd
}

/// Latched on success only, so a failed oneshot holds its dependents. No new session: nothing
/// signals a oneshot's group.
fn oneshot(latches: &Latches, manifest: &Manifest, name: &str, unit: &Unit) -> ExitCode {
    let command = &unit.command;

    let status = spawn_logged(&mut command_argv(manifest, unit, command))
        .and_then(|mut child| child.wait());

    match status {
        Ok(status) if status.success() => {
            if let Err(e) = latches.stamp(name) {
                eprintln!("harmonix-rc job {name}: stamping latch: {e}");
                return ExitCode::from(1);
            }
            ExitCode::SUCCESS
        }
        Ok(status) => {
            eprintln!(
                "{name}: exited {}, so {} is not being touched - anything requiring it waits",
                status.code().unwrap_or(-1),
                latches.ready(name).display()
            );
            ExitCode::from(1)
        }
        Err(e) => {
            eprintln!("{name}: could not be started: {e} - anything requiring it waits");
            ExitCode::from(1)
        }
    }
}

fn service(latches: &Latches, manifest: &Manifest, name: &str, unit: &Unit) -> ExitCode {
    match &unit.readiness_command {
        // The readiness wait runs in a thread beside the daemon, and latches only on success:
        // a check that gives up means the daemon is not ready.
        Some(readiness) => {
            let readiness = readiness.clone();
            let shell = manifest.shell.clone();
            let ready_path = latches.ready(name).to_path_buf();
            let latch_dir = manifest.latch_dir.clone();
            let unit_name = name.to_string();

            std::thread::spawn(move || {
                let ok = spawn_logged(Command::new(&shell).arg("-c").arg(&readiness))
                    .and_then(|mut child| child.wait())
                    .map(|s| s.success())
                    .unwrap_or(false);

                if ok {
                    if let Err(e) = Latches::new(&latch_dir).stamp(&unit_name) {
                        eprintln!("harmonix-rc job {unit_name}: stamping latch: {e}");
                    }
                } else {
                    eprintln!(
                        "{unit_name}: readiness gave up, so {} is not being touched",
                        ready_path.display()
                    );
                }
            });
        }

        // s6 readiness: latched by `supervise` when the daemon writes its newline
        None if unit.readiness_s6.is_some() => {}

        // `fork` readiness: up once running (the contract refuses notify here)
        None => {
            if let Err(e) = latches.stamp(name) {
                eprintln!("harmonix-rc job {name}: stamping latch: {e}");
            }
        }
    }

    supervise(latches, manifest, name, unit)
}

/// The respawn loop. The stop file is checked after the child is reaped: `rc.shutdown` and
/// `switch.deactivate` write it before signalling, so a TERM is not answered by a restart.
fn supervise(latches: &Latches, manifest: &Manifest, name: &str, unit: &Unit) -> ExitCode {
    let command = &unit.command;

    let stop = latches.stop(name);
    let pidfile = latches.pid(name);

    loop {
        // s6 readiness: the daemon gets the write end as descriptor 3, named after its flag
        let notify = match &unit.readiness_s6 {
            Some(flag) => match proc::pipe() {
                Ok(pipe) => Some((flag, pipe)),
                Err(e) => {
                    eprintln!("{name}: no readiness pipe: {e} - latching at start instead");
                    let _ = latches.stamp(name);
                    None
                }
            },
            None => None,
        };

        let full = match &notify {
            Some((flag, _)) if !flag.is_empty() => format!("{command} {flag} {NOTIFY_FD}"),
            _ => command.clone(),
        };

        let mut cmd = command_argv(manifest, unit, &full);
        if let Some((_, (_, write))) = &notify {
            proc::pass_fd(&mut cmd, write, NOTIFY_FD);
        }
        let child = spawn_logged(proc::in_new_session(&mut cmd));

        // ours closed, so the read end sees EOF if the daemon exits without a newline
        if let Some((_, (read, write))) = notify {
            drop(write);
            let path = latches.ready(name);
            let latch_dir = manifest.latch_dir.clone();
            let unit_name = name.to_string();
            std::thread::spawn(move || {
                if proc::read_line(read) && !Latches::exists(&path) {
                    if let Err(e) = Latches::new(&latch_dir).stamp(&unit_name) {
                        eprintln!("harmonix-rc job {unit_name}: stamping latch: {e}");
                    }
                }
            });
        }

        match child {
            Ok(mut child) => {
                // the child leads its own session, so its pid is the group that stopping signals
                let _ = std::fs::write(&pidfile, child.id().to_string());
                let _ = child.wait();
                let _ = std::fs::remove_file(&pidfile);
            }
            Err(e) => {
                eprintln!("{name}: could not be started: {e}");
            }
        }

        if Latches::exists(&stop) {
            return ExitCode::SUCCESS;
        }

        proc::sleep(RESPAWN_BACKOFF);
    }
}
