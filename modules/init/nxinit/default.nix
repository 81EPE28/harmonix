# A providers.services implementation backed by nxinit
# (github.com/bunless/nxinit), which only runs one child, reaps, and answers reboot and
# poweroff signals.
#
# Supervision comes from finix-rc, shared with sinit (providers/services/thin.nix). This module
# has only what is nxinit's own: the package, signals, Ctrl-Alt-Del and /dev/fd.
#
# pkgs/nxinit patches two things in: a configurable rc.init, and running rc.shutdown on a
# shutdown signal instead of rebooting at once. nxinit is WIP upstream; this is tested in VMs
# only.
#
# No notify/s6 or pidfile readiness, no start/stop timeouts.
{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.providers.services;

  thin = import ../../providers/services/thin.nix { inherit pkgs lib; };
  entry = thin.entryPointsFor cfg;

  # From pkgs/nxinit. Its rc.init and rc.shutdown paths are compiled in.
  nxinit' = pkgs.callPackage ../../../pkgs/nxinit {
    inherit (entry) rcinit rcshutdown;
  };
in
{
  options.nxinit.enable = lib.mkOption {
    type = lib.types.bool;
    default = false;
    example = true;
    description = ''
      Whether to boot nxinit as PID 1, supervised by finix-rc. Sets
      {option}`providers.services.backend` to `nxinit` by default.
    '';
  };

  options.providers.services = {
    backend = lib.mkOption {
      type = lib.types.enum [ "nxinit" ];
    };
  };

  config = lib.mkMerge [
    (lib.mkIf config.nxinit.enable {
      providers.services.backend = lib.mkDefault "nxinit";
    })

    (lib.mkIf (cfg.backend == "nxinit") {
      providers.services.supportedFeatures = thin.supportedFeatures;

      providers.services.exec = [ (lib.getExe' nxinit' "nxinit") ];

      # /dev/fd: nxinit execs through a file descriptor, so a script interpreter is handed
      # /dev/fd/N. udev creates /dev/fd only later, so finix-init links it before the exec. Not
      # needed once rc.init is an ELF.
      #
      # nxinit and finix-rc mount nothing, so finix-init mounts these.
      providers.services.initPaths = {
        "/dev/fd".symlink.target = "/proc/self/fd";
      }
      // lib.getAttrs [
        "/sys/fs/cgroup"
        "/dev/pts"
        "/dev/shm"
        "/dev/mqueue"
      ] (import ../../providers/services/init-paths.nix { inherit config; });

      # Shutdown is a signal to pid 1; nxinit then runs rc.shutdown.
      providers.services.shutdownCommands =
        let
          signal =
            sig:
            pkgs.writeShellScript "nxinit-${sig}" ''
              exec ${lib.getExe' pkgs.coreutils "kill"} -s ${sig} 1
            '';
        in
        {
          # USR1 reboots and USR2 powers off (sinit differs). halt is poweroff.
          #
          # Ctrl-Alt-Del does nothing: nxinit does not handle SIGINT.
          poweroff = signal "USR2";
          halt = signal "USR2";
          reboot = signal "USR1";
        };

      providers.services.ctl.status = thin.statusFor cfg;

      providers.services.switch = thin.switchFor cfg;
    })
  ];
}
