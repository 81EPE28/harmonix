{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.finit;
in
{
  imports = [
    ./initrd.nix
    ./mount.nix
    ./options.nix
    ./providers.services.nix
  ];

  config = {
    assertions = [
      {
        assertion = lib.versionAtLeast config.finit.package.version "5.0";
        message = "finit version must be at least 5.0";
      }
    ];

    finit.settings = lib.mkMerge [
      {
        inherit (cfg) readiness runlevel;
      }
      (lib.mkIf (cfg.environment != { }) { inherit (cfg) environment; })
      (lib.mkIf (cfg.cgroups != { }) { cgroup = cfg.cgroups; })
      (lib.mkIf (cfg.rlimits != { }) { rlimit = cfg.rlimits; })
    ];

    # TODO: decide a reasonable default here... user can override if needed
    finit.path = [
      config.programs.coreutils.package
      pkgs.findutils
      pkgs.gnugrep
      pkgs.gnused
      cfg.package

      # required by finit on shutdown
      pkgs.util-linux.mount

      # for finit log rotation
      pkgs.gzip
    ];

    finit.environment = lib.mkIf (cfg.path != [ ]) {
      PATH = lib.makeBinPath cfg.path;
    };

    environment.systemPackages = [
      cfg.package
    ];

    finit.tmpfiles.rules = [
      "d /etc/finit.d/enabled 0755"
    ];

    # Ctrl-Alt-Del: finit turns SIGINT into the `sys/key/ctrlaltdel` condition. Other backends
    # do not handle it yet.
    finit.tasks.ctrl-alt-del = {
      description = "rebooting system";
      runlevel = "12345789";
      conditions = "sys/key/ctrlaltdel";
      command = "${cfg.package}/bin/initctl reboot";
    };

    system.switch.inhibitors.finit-format = "libconfuse";
  };
}
