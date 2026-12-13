//! Everything finix-init does that depends on which kernel it is PID 1 under.
//!
//! The rest of the binary - reading `finix-init.json`, the `pre` steps, activation, the
//! generation's symlinks, the exec and the rescue shell - is plain POSIX and is written once in
//! `main.rs`. What differs between kernels is small and is all here, behind the same five names in
//! each module:
//!
//!   - `early()`: whatever has to exist before the boot parameters can be read
//!   - `param(name)`, and `INIT_PARAM`: a boot parameter by name, and the name of the one which
//!     says where the init is. That is how the toplevel is found when `finix_system` is absent
//!   - `adopt_root(root)`: turning what the kernel mounted into the declared `/`, where they differ
//!   - `mount(source, target, fstype, options)`: one filesystem, from fstab-style options
//!   - `resolve_device(device)`: a stable device name such as `PARTUUID=` to a node mount can use
//!
//! Adding a kernel means adding a module with those five things. Nothing in `main.rs` should need
//! to change.

#[cfg(target_os = "linux")]
mod linux;
#[cfg(target_os = "linux")]
mod partuuid;
#[cfg(target_os = "linux")]
pub use linux::*;

#[cfg(target_os = "freebsd")]
mod freebsd;
#[cfg(target_os = "freebsd")]
pub use freebsd::*;

#[cfg(not(any(target_os = "linux", target_os = "freebsd")))]
compile_error!("finix-init knows how to be PID 1 under Linux and FreeBSD: see src/sys/mod.rs for what another kernel needs");
