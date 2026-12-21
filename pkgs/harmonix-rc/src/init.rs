//! rc.init: the one child a thin init starts, which must never return (neither init restarts
//! it).
//!
//! Each job is its own process, so `switch.activate` can start one later the same way. Once
//! all are launched, this reaps them.

use crate::latch::Latches;
use crate::manifest::Manifest;
use crate::proc;
use std::process::{Command, ExitCode};
use std::time::Duration;

pub fn run(manifest: &Manifest, manifest_path: &str) -> ExitCode {
    let latches = Latches::new(&manifest.latch_dir);
    if let Err(e) = latches.ensure() {
        eprintln!("harmonix-rc init: {}: {e}", manifest.latch_dir);
        return ExitCode::from(1);
    }

    // /proc/self/exe, so jobs run this binary rather than one named in a file
    let Ok(exe) = std::env::current_exe() else {
        eprintln!("harmonix-rc init: cannot read /proc/self/exe, so jobs cannot be started");
        return ExitCode::from(1);
    };

    // every unit in the manifest gets a job; shutdown units are not in it
    for name in manifest.units.keys() {
        let spawned = Command::new(&exe)
            .arg("job")
            .arg(manifest_path)
            .arg(name)
            .spawn();

        if let Err(e) = spawned {
            eprintln!("harmonix-rc init: {name}: {e}");
        }
    }

    // Reap children as they exit. With none left (all oneshots done), sleep: this must not
    // return.
    loop {
        if !proc::reap_one() {
            proc::sleep(Duration::from_secs(3600));
        }
    }
}
