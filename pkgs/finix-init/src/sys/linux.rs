//! finix-init under Linux.

use std::fs;

use rustix::mount::{mount as mount2, MountFlags};

use super::partuuid;
use crate::{is_mounted, rescue, Root};

/// The parameter naming the init, which the kernel leaves on the command line even when it exec'd
/// something else.
pub const INIT_PARAM: &str = "init";

/// /proc, because the next thing finix-init does is read from it.
///
/// With an initrd this has been mounted since stage 1 and survived the switch_root. With none,
/// nothing has mounted anything, and the failure that produces is misleading: reading
/// /proc/cmdline gets ENOENT, which looks like a kernel that was passed no command line rather
/// than a /proc that is not there.
pub fn early() {
    ensure_proc();
}

fn ensure_proc() {
    if is_mounted("/proc") {
        return;
    }
    // an initramfs holds what was put in it and nothing else, so the mount point may not exist -
    // and mount(2) on a missing path fails with the same ENOENT as a missing device
    if let Err(e) = fs::create_dir_all("/proc") {
        say!("cannot create /proc: {e}");
        return;
    }
    let flags = MountFlags::NOSUID | MountFlags::NODEV | MountFlags::NOEXEC;
    if let Err(e) = mount2("proc", "/proc", "proc", flags, "") {
        say!("cannot mount proc on /proc: {e}");
    }
}

/// A parameter from the kernel command line.
///
/// The first time it is given, except for `init=`, where it is the last: that is the one the
/// kernel itself acted on, each `init=` replacing the one before.
pub fn param(name: &str) -> Option<String> {
    let cmdline = fs::read_to_string("/proc/cmdline").ok()?;
    let prefix = format!("{name}=");
    let mut values = cmdline
        .split_whitespace()
        .filter_map(|p| p.strip_prefix(prefix.as_str()).map(str::to_string));
    if name == INIT_PARAM {
        values.last()
    } else {
        values.next()
    }
}

/// Split a fstab-style option list into mount(2)'s two arguments.
///
/// They are two different things and this was passing them as one. `nosuid` is a bit in the flags
/// word; `subvol=nix` is a string the filesystem parses. Handing the whole list over as data meant
/// a filesystem being asked to make sense of `nosuid`, and `defaults` - which is fstab's way of
/// saying nothing at all - being passed through as though it meant something.
fn split_options(options: &[String]) -> (MountFlags, String) {
    let mut flags = MountFlags::empty();
    let mut data: Vec<&str> = Vec::new();

    for opt in options {
        match opt.as_str() {
            // fstab's word for "no options", which is not an option
            "defaults" => {}

            "nosuid" => flags |= MountFlags::NOSUID,
            "nodev" => flags |= MountFlags::NODEV,
            "noexec" => flags |= MountFlags::NOEXEC,
            "ro" => flags |= MountFlags::RDONLY,
            "sync" => flags |= MountFlags::SYNCHRONOUS,
            "dirsync" => flags |= MountFlags::DIRSYNC,
            "noatime" => flags |= MountFlags::NOATIME,
            "nodiratime" => flags |= MountFlags::NODIRATIME,
            "relatime" => flags |= MountFlags::RELATIME,
            "strictatime" => flags |= MountFlags::STRICTATIME,
            "silent" => flags |= MountFlags::SILENT,

            // `rw` and `atime` are the absence of their opposites rather than bits of their own
            "rw" | "atime" | "suid" | "dev" | "exec" | "async" => {}

            // everything else is the filesystem's business
            other => data.push(other),
        }
    }

    (flags, data.join(","))
}

pub fn mount(source: &str, target: &str, fstype: &str, options: &[String]) -> Result<(), String> {
    let (flags, data) = split_options(options);
    mount2(source, target, fstype, flags, data.as_str()).map_err(|e| e.to_string())
}

/// `PARTUUID=` to a device node by reading the partition tables: see partuuid.rs.
pub fn resolve_device(device: &str) -> Result<String, String> {
    partuuid::resolve(device)
}

/// Make every mount below `/` private, and then put the declared root in place if there is one.
///
/// Private first, because `pivot_root` refuses - EINVAL - if the new root or its parent is shared,
/// and what makes them shared is not anything here: it is whatever the kernel or a previous stage
/// set up. Asking for private propagation costs nothing when they already are.
pub fn adopt_root(root: Option<&Root>) {
    // `mount_change` rather than `mount`: propagation is its own operation with its own flag set,
    // not a flag on a mount. Asking for it through MountFlags is a compile error rather than a
    // silent no-op, which is the good outcome.
    if let Err(e) = rustix::mount::mount_change(
        "/",
        rustix::mount::MountPropagationFlags::REC | rustix::mount::MountPropagationFlags::PRIVATE,
    ) {
        say!("cannot make / private: {e} - pivot_root may refuse");
    }

    let Some(root) = root else { return };
    pivot_to_declared_root(root);

    // and /proc again, because the pivot took the one `early` mounted with it.
    //
    // Everything mounted before a pivot_root stays under the old root, which is detached a
    // moment later, so the mount made for this binary's own use is simply gone - and nothing
    // puts it back in time. `mounts` is the backend's list and finit is not on it: finit mounts
    // /proc itself, which it does after this process has exec'd it, which is after activation.
    // So activation ran without /proc, and said so in the one line of it that reads a sysctl:
    //
    //   .../activate: line 92: /proc/sys/kernel/modprobe: No such file or directory
    //   Activation script snippet 'modprobe' failed (1)
    //
    // Here rather than in `mounts`, for the same reason `early` is: /proc is this binary's own
    // prerequisite and not a thing the configuration should have to ask for twice.
    ensure_proc();
}

const TMPFS_MAGIC: i64 = 0x0102_1994;

fn is_tmpfs(path: &str) -> bool {
    rustix::fs::statfs(path)
        .map(|s| s.f_type as i64 == TMPFS_MAGIC)
        .unwrap_or(false)
}

/// Put the declared root in place, with what the kernel mounted taken back out of the way.
///
/// The sequence matters and each step is there for a reason:
///
///   - the tmpfs is mounted on a directory *of the current root*, which is whatever the kernel was
///     given. That leaves an empty `/.finix-root` behind on it, which is the price of having
///     somewhere to stand: pivot_root needs both paths to exist before either is the root.
///   - the old root goes somewhere disposable rather than somewhere useful. What the kernel mounted
///     is the store's own filesystem, mounted as declared, so moving it to its mountpoint would
///     look like the shortcut - but it would carry this binary's pre-pivot /proc and anything
///     else under it along, and it was mounted with the kernel's flags rather than the entry's.
///     What puts the store at /nix is the configuration's own entry for it, mounted a step later
///     with the options the machine asked for.
///   - `chdir("/")` after, because pivot_root leaves the working directory on the old root, and a
///     process holding that would keep it busy.
///   - and then it is detached, which is the one part that cannot be left for later. Everything
///     mounted before the pivot went with the old root - /proc, above - so leaving it in place
///     means a second /proc under a dot-directory for the life of the system, over a filesystem
///     nothing is ever going to unmount. Lazily, because this binary is running out of it:
///     MNT_DETACH takes the subtree out of the namespace and lets the last reference close it,
///     and the last reference is this process exec'ing out of the store's real mount.
fn pivot_to_declared_root(root: &Root) {
    if root.fs_type != "tmpfs" {
        return;
    }
    if is_tmpfs("/") {
        // a stage already built this, or the kernel did. Nothing to do.
        return;
    }

    say!("/ is not the declared tmpfs; pivoting");

    let new_root = "/.finix-root";
    let old_root = format!("{new_root}/.old-root");

    if let Err(e) = fs::create_dir_all(new_root) {
        rescue(&format!("cannot create {new_root}: {e}"));
    }

    // the same split as every other mount: `size=6G` is tmpfs's to parse, `nosuid` is a bit in
    // the flags word, and `defaults` is fstab saying nothing at all. Joining them and handing the
    // lot over as data asks tmpfs to make sense of words that were never meant for it.
    if let Err(e) = mount("tmpfs", new_root, "tmpfs", &root.options) {
        rescue(&format!(
            "cannot mount the declared tmpfs on {new_root}: {e}"
        ));
    }

    if let Err(e) = fs::create_dir_all(&old_root) {
        rescue(&format!("cannot create {old_root}: {e}"));
    }

    if let Err(e) = rustix::process::pivot_root(new_root, &old_root) {
        rescue(&format!(
            "pivot_root({new_root}, {old_root}) failed: {e} - / may still be shared"
        ));
    }

    if let Err(e) = rustix::process::chdir("/") {
        say!("cannot chdir to the new root: {e}");
    }

    if let Err(e) = rustix::mount::unmount("/.old-root", rustix::mount::UnmountFlags::DETACH) {
        // not fatal: what it costs is a mount nothing can see rather than a boot
        say!("cannot detach the old root: {e}");
    } else if let Err(e) = fs::remove_dir("/.old-root") {
        say!("cannot remove /.old-root: {e}");
    }
}
