# A providers.services implementation backed by sinit (suckless.org), which only runs one
# child, reaps, and answers poweroff and reboot signals.
#
# Supervision comes from finix-rc, shared with nxinit (providers/services/thin.nix). This module
# has only what is sinit's own: the package, signals and Ctrl-Alt-Del.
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

  sinit' = pkgs.sinit.override {
    inherit (entry) rcinit rcshutdown;
  };
in
{
  options.sinit.enable = lib.mkOption {
    type = lib.types.bool;
    default = false;
    example = true;
    description = ''
      Whether to boot sinit as PID 1, supervised by finix-rc. Sets
      {option}`providers.services.backend` to `sinit` by default.
    '';
  };

  options.providers.services = {
    backend = lib.mkOption {
      type = lib.types.enum [ "sinit" ];
    };
  };

  config = lib.mkMerge [
    (lib.mkIf config.sinit.enable {
      providers.services.backend = lib.mkDefault "sinit";
    })

    (lib.mkIf (cfg.backend == "sinit") {
      providers.services.supportedFeatures = thin.supportedFeatures;

      providers.services.exec = [ (lib.getExe' sinit' "sinit") ];

      # sinit and finix-rc mount nothing, so finix-init mounts these
      providers.services.initPaths = lib.getAttrs [
        "/sys/fs/cgroup"
        "/dev/pts"
        "/dev/shm"
        "/dev/mqueue"
      ] (import ../../providers/services/init-paths.nix { inherit config; });

      # Shutdown is a signal to pid 1 (USR1 poweroff, INT reboot); sinit then runs rc.shutdown.
      # INT is also Ctrl-Alt-Del. halt is poweroff.
      providers.services.shutdownCommands =
        let
          signal =
            sig:
            pkgs.writeShellScript "sinit-${sig}" ''
              exec ${lib.getExe' pkgs.coreutils "kill"} -s ${sig} 1
            '';
        in
        {
          poweroff = signal "USR1";
          halt = signal "USR1";
          reboot = signal "INT";
        };

      # unit states for initctl
      providers.services.ctl.status = thin.statusFor cfg;

      providers.services.switch = thin.switchFor cfg;
    })
  ];
}
