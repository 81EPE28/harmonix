//! `initctl`: one front-end for inspecting and controlling units, whatever the init.
//!
//! Each backend supplies the commands (see manifest.rs); this picks which to run, including a
//! user's supervisor. Tested by tests/providers/core/initctl.nix and
//! tests/providers/initctl-trees.nix.

mod manifest;
mod resolve;

use manifest::Manifest;
use std::io::Write;
use std::os::unix::process::CommandExt;
use std::process::{Command, ExitCode, Stdio};

fn usage() -> ExitCode {
    eprintln!(
        "usage: initctl <command> [unit] [--user <name> | --system]

  list                 every unit, in every tree
  status <unit>        one unit's state
  start|stop <unit>    ...
  restart <unit>       stop then start, unless the backend has its own
  reboot|poweroff|halt the machine

A unit is named on its own and found in your own tree first, then the system's.
`--system` forces the system tree for a name that is in both; `--user` names
another user's."
    );
    ExitCode::from(2)
}

/// The caller's user name (`getpwuid`, an NSS lookup), which decides whether an unqualified
/// name means the caller's own tree.
fn whoami() -> String {
    unsafe {
        let passwd = libc::getpwuid(libc::geteuid());
        if passwd.is_null() {
            return String::new();
        }

        std::ffi::CStr::from_ptr((*passwd).pw_name)
            .to_string_lossy()
            .into_owned()
    }
}

/// Run a command line and collect its stdout (the `status` commands' `name<TAB>state`).
fn capture(shell: &str, command: &str) -> Option<String> {
    let out = Command::new(shell).arg("-c").arg(command).output().ok()?;
    Some(String::from_utf8_lossy(&out.stdout).into_owned())
}

fn states(shell: &str, command: &str) -> Vec<(String, String)> {
    capture(shell, command)
        .unwrap_or_default()
        .lines()
        .filter_map(|line| line.split_once('\t'))
        .map(|(unit, state)| (unit.to_string(), state.to_string()))
        .collect()
}

/// Pass the unit name on stdin, as `switch-to-configuration` does.
fn feed(shell: &str, command: &str, unit: &str) -> std::io::Result<std::process::ExitStatus> {
    let mut child = Command::new(shell)
        .arg("-c")
        .arg(command)
        .stdin(Stdio::piped())
        .spawn()?;

    if let Some(stdin) = child.stdin.as_mut() {
        writeln!(stdin, "{unit}")?;
    }
    drop(child.stdin.take());

    child.wait()
}

/// Run a user supervisor's command, split into an argv, with the subcommand and name appended.
fn user_ctl(ctl: &str, command: &str, unit: &str) -> std::io::Result<std::process::ExitStatus> {
    let mut argv = ctl.split_whitespace();

    let Some(program) = argv.next() else {
        return Err(std::io::Error::other("empty user ctl command"));
    };

    Command::new(program)
        .args(argv)
        .arg(command)
        .arg(unit)
        .status()
}

/// Exec the backend's shutdown command, which may never return.
fn shutdown(shell: &str, command: Option<&String>) -> ExitCode {
    let Some(command) = command else {
        eprintln!("initctl: this backend supplies no command for that");
        return ExitCode::from(1);
    };

    let error = Command::new(shell).arg("-c").arg(command).exec();
    eprintln!("initctl: {command}: {error}");
    ExitCode::from(1)
}

struct Args {
    command: String,
    unit: Option<String>,
    tree: Option<String>,
}

/// Parse arguments in any order.
fn parse(argv: &[String]) -> Option<Args> {
    let mut command = None;
    let mut unit = None;
    let mut tree = None;

    let mut rest = argv.iter();

    while let Some(arg) = rest.next() {
        match arg.as_str() {
            "--user" => tree = Some(rest.next()?.clone()),
            "--system" => tree = Some("system".to_string()),
            _ if arg.starts_with('-') => return None,
            _ if command.is_none() => command = Some(arg.clone()),
            _ if unit.is_none() => unit = Some(arg.clone()),
            _ => return None,
        }
    }

    Some(Args {
        command: command?,
        unit,
        tree,
    })
}

fn list(manifest: &Manifest) -> ExitCode {
    println!("{:<10} {:<28} {}", "TREE", "UNIT", "STATE");

    for (unit, state) in states(&manifest.shell, &manifest.system.status) {
        println!("{:<10} {:<28} {}", "system", unit, state);
    }

    for (user, tree) in &manifest.users {
        for (unit, state) in states(&manifest.shell, &tree.status) {
            println!("{user:<10} {unit:<28} {state}");
        }
    }

    ExitCode::SUCCESS
}

fn act(manifest: &Manifest, args: &Args) -> ExitCode {
    let Some(unit) = &args.unit else {
        return usage();
    };

    let tree = match resolve::resolve(&manifest.index, unit, args.tree.as_deref(), &whoami()) {
        Ok(tree) => tree,
        Err(e) => {
            // to stderr, with a failing status
            eprintln!("{e}");
            return ExitCode::from(1);
        }
    };

    if tree == "system" {
        let system = &manifest.system;

        let status = match args.command.as_str() {
            "status" => {
                for (name, state) in states(&manifest.shell, &system.status) {
                    if name == *unit {
                        println!("{state}");
                    }
                }
                return ExitCode::SUCCESS;
            }
            "start" => feed(&manifest.shell, &system.activate, unit),
            "stop" => feed(&manifest.shell, &system.deactivate, unit),
            "restart" => feed(&manifest.shell, &system.deactivate, unit)
                .and_then(|_| feed(&manifest.shell, &system.activate, unit)),
            _ => return usage(),
        };

        return match status {
            Ok(status) if status.success() => ExitCode::SUCCESS,
            Ok(_) => ExitCode::from(1),
            Err(e) => {
                eprintln!("initctl: {unit}: {e}");
                ExitCode::from(1)
            }
        };
    }

    let Some(user) = manifest.users.get(&tree) else {
        eprintln!("initctl: no supervisor for '{tree}'");
        return ExitCode::from(1);
    };

    match user_ctl(&user.ctl, &args.command, unit) {
        Ok(status) if status.success() => ExitCode::SUCCESS,
        Ok(_) => ExitCode::from(1),
        Err(e) => {
            eprintln!("initctl: {unit}: {e}");
            ExitCode::from(1)
        }
    }
}

fn main() -> ExitCode {
    let argv: Vec<String> = std::env::args().skip(1).collect();

    // the manifest comes first, supplied by the wrapper in ctl.nix
    let [manifest_path, rest @ ..] = argv.as_slice() else {
        return usage();
    };

    let manifest = match Manifest::load(manifest_path) {
        Ok(manifest) => manifest,
        Err(e) => {
            eprintln!("initctl: {e}");
            return ExitCode::from(1);
        }
    };

    let Some(args) = parse(rest) else {
        return usage();
    };

    match args.command.as_str() {
        "list" => list(&manifest),
        "status" | "start" | "stop" | "restart" => act(&manifest, &args),
        "reboot" => shutdown(&manifest.shell, manifest.shutdown.reboot.as_ref()),
        "poweroff" => shutdown(&manifest.shell, manifest.shutdown.poweroff.as_ref()),
        "halt" => shutdown(&manifest.shell, manifest.shutdown.halt.as_ref()),
        _ => usage(),
    }
}
