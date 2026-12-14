//! The commands each backend supplied, as one file. Every entry is a command line; this program
//! only picks one, so a new backend needs no change here.

use crate::resolve::Entry;
use serde::Deserialize;
use std::collections::BTreeMap;

#[derive(Debug, Deserialize)]
pub struct Manifest {
    /// the shell that runs these command lines
    pub shell: String,

    /// which tree owns each name, decided at build time
    pub index: Vec<Entry>,

    pub system: System,

    #[serde(default)]
    pub users: BTreeMap<String, UserTree>,

    #[serde(default)]
    pub shutdown: Shutdown,
}

#[derive(Debug, Deserialize)]
pub struct System {
    /// prints every unit as `name<TAB>state`, in the contract's vocabulary
    pub status: String,

    /// both take unit names on stdin, one per line, as for `switch`
    pub activate: String,
    pub deactivate: String,
}

#[derive(Debug, Deserialize)]
pub struct UserTree {
    /// takes a subcommand and a unit name as arguments, as `dinitctl` does. Split on whitespace.
    pub ctl: String,
    pub status: String,
}

#[derive(Debug, Default, Deserialize)]
pub struct Shutdown {
    #[serde(default)]
    pub reboot: Option<String>,
    #[serde(default)]
    pub poweroff: Option<String>,
    #[serde(default)]
    pub halt: Option<String>,
}

impl Manifest {
    pub fn load(path: &str) -> Result<Self, String> {
        let text =
            std::fs::read_to_string(path).map_err(|e| format!("reading manifest {path}: {e}"))?;
        serde_json::from_str(&text).map_err(|e| format!("parsing manifest {path}: {e}"))
    }
}
