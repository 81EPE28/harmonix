//! `/run/providers-services`, this backend's entire runtime state. `switch`, `ctl status`
//! and boot measurement read it too, so the layout is stable.
//!
//!   `<unit>.ready`        the latch. Its existence is the readiness signal every dependent
//!                         waits on; its contents are the moment it was written.
//!   `<unit>.pid`          the supervised child's pid, present only while it is alive.
//!   `<unit>.stop`         "do not respawn" - written before the signal, removed before a
//!                         fresh start. See `job::supervise`.
//!   `<unit>.fingerprint`  which generation's definition this job was launched from.

use std::fs;
use std::io;
use std::path::{Path, PathBuf};

pub struct Latches {
    dir: PathBuf,
}

impl Latches {
    pub fn new(dir: &str) -> Self {
        Self {
            dir: PathBuf::from(dir),
        }
    }


    /// called first by every subcommand that writes; a job may start long after boot
    pub fn ensure(&self) -> io::Result<()> {
        fs::create_dir_all(&self.dir)
    }

    pub fn ready(&self, unit: &str) -> PathBuf {
        self.dir.join(format!("{unit}.ready"))
    }

    pub fn pid(&self, unit: &str) -> PathBuf {
        self.dir.join(format!("{unit}.pid"))
    }

    pub fn stop(&self, unit: &str) -> PathBuf {
        self.dir.join(format!("{unit}.stop"))
    }

    pub fn fingerprint(&self, unit: &str) -> PathBuf {
        self.dir.join(format!("{unit}.fingerprint"))
    }

    /// The latch holds /proc/uptime at creation: monotonic and 10ms-precise. Mtimes are whole
    /// seconds and jump when the RTC sets the clock.
    pub fn stamp(&self, unit: &str) -> io::Result<()> {
        let uptime = fs::read_to_string("/proc/uptime").unwrap_or_default();
        let secs = uptime.split_whitespace().next().unwrap_or("0").to_string();
        fs::write(self.ready(unit), secs)
    }

    pub fn write_fingerprint(&self, unit: &str, fingerprint: &str) -> io::Result<()> {
        fs::write(self.fingerprint(unit), fingerprint)
    }

    /// `[ -e ]`, following symlinks as `harmonix-wait` does
    pub fn exists(path: &Path) -> bool {
        path.metadata().is_ok()
    }

    /// Every unit with a `.pid` right now, by name.
    pub fn with_suffix(&self, suffix: &str) -> Vec<String> {
        let Ok(entries) = fs::read_dir(&self.dir) else {
            return Vec::new();
        };

        let mut names: Vec<String> = entries
            .flatten()
            .filter_map(|e| {
                let name = e.file_name().into_string().ok()?;
                name.strip_suffix(suffix).map(|s| s.to_string())
            })
            .collect();

        names.sort();
        names
    }

    pub fn read_pid(&self, unit: &str) -> Option<i32> {
        fs::read_to_string(self.pid(unit))
            .ok()?
            .trim()
            .parse::<i32>()
            .ok()
    }
}
