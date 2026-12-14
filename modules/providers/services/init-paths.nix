# Standard early filesystems as `providers.services.initPaths` entries, shared by backends:
# `lib.getAttrs [ "/dev/pts" ... ] (import ./init-paths.nix { inherit config; })`.
{ config }:
{
  "/sys".mount = {
    device = "sys";
    fsType = "sysfs";
    options = [
      "nosuid"
      "nodev"
      "noexec"
    ];
  };

  # inits that manage cgroups (finit) claim this instead
  "/sys/fs/cgroup".mount = {
    device = "cgroup2";
    fsType = "cgroup2";
    options = [
      "nosuid"
      "nodev"
      "noexec"
    ];
  };

  "/dev".mount = {
    device = "devtmpfs";
    fsType = "devtmpfs";
    options = [ "nosuid" ];
  };

  # ptys owned by the tty group, mode 0620 so `write` and `wall` work. ptmxmode, because
  # /dev/ptmx is otherwise mode 0000.
  "/dev/pts".mount = {
    device = "devpts";
    fsType = "devpts";
    options = [
      "nosuid"
      "noexec"
      "gid=${toString config.ids.gids.tty}"
      "mode=0620"
      "ptmxmode=0666"
    ];
  };

  # POSIX shared memory. Sticky, so users cannot remove each other's segments.
  "/dev/shm".mount = {
    device = "shm";
    fsType = "tmpfs";
    options = [
      "nosuid"
      "nodev"
      "mode=1777"
    ];
  };

  "/dev/mqueue".mount = {
    device = "mqueue";
    fsType = "mqueue";
    options = [
      "nosuid"
      "nodev"
      "noexec"
    ];
  };

  "/run".mount = {
    device = "tmpfs";
    fsType = "tmpfs";
    options = [
      "nosuid"
      "nodev"
    ];
  };
}
