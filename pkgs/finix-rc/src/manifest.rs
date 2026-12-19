//! The generation, as one file written by Nix.
//!
//! The graph is resolved at evaluation: `requires` is the list of latches to wait for. One file,
//! since `activate` and `shutdown` need units other than their own.

use serde::Deserialize;
use std::collections::BTreeMap;

#[derive(Debug, Deserialize)]
pub struct Manifest {
    /// the runtime directory, `/run/providers-services` (elsewhere in tests)
    pub latch_dir: String,

    /// the shell that runs a unit's `command`
    pub shell: String,

    /// `chpst -u user[:group]`; see `job::privileged_argv`
    pub chpst: String,

    /// the shutdown units as one script in dependency order, if any (not in `units`)
    #[serde(default)]
    pub shutdown_command: Option<String>,

    pub units: BTreeMap<String, Unit>,
}

#[derive(Debug, Deserialize)]
pub struct Unit {
    /// what `switch.list` reports, written when the job starts
    pub fingerprint: String,

    /// the latches to wait for, already resolved: the unit's `requires`, exactly.
    #[serde(default)]
    pub requires: Vec<String>,

    pub kind: Kind,

    /// what the job runs
    pub command: String,

    #[serde(default)]
    pub user: Option<String>,
    #[serde(default)]
    pub group: Option<String>,

    /// prepended to PATH
    #[serde(default)]
    pub path: Vec<String>,

    #[serde(default)]
    pub environment: BTreeMap<String, String>,

    /// `None` is `fork` readiness. Otherwise a command that blocks until the daemon is live.
    #[serde(default)]
    pub readiness_command: Option<String>,

    /// s6 readiness: the daemon writes a newline to a descriptor it is given. `Some` holds the
    /// flag that names the descriptor, which may be empty when the daemon needs none.
    #[serde(default)]
    pub readiness_s6: Option<String>,

    /// the logger its output is piped to, as an argv, or none
    #[serde(default)]
    pub log_command: Option<Vec<String>>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Kind {
    /// runs once and is expected to finish. Latches on success and only on success.
    Oneshot,
    /// runs until stopped, and is restarted if it stops on its own.
    Service,
}

impl Manifest {
    pub fn load(path: &str) -> Result<Self, String> {
        let text =
            std::fs::read_to_string(path).map_err(|e| format!("reading manifest {path}: {e}"))?;
        serde_json::from_str(&text).map_err(|e| format!("parsing manifest {path}: {e}"))
    }
}
