# A providers.services implementation backed by harmonix-rc (pkgs/harmonix-rc). It is not PID 1: it
# runs under a minimal init chosen with providers.init.backend, such as sinit or nxinit.
#
# No notify or pidfile readiness, no start/stop timeouts.
{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.providers.services;

  thin = import ../../providers/services/thin.nix { inherit pkgs lib; };
in
{
  imports = [ ./initrd.nix ];

  options.harmonix-rc.enable = lib.mkOption {
    type = lib.types.bool;
    default = false;
    example = true;
    description = ''
      Whether to supervise services with harmonix-rc. Sets {option}`providers.services.backend` to
      `harmonix-rc` by default. It needs a PID 1 to run under; see {option}`providers.init.backend`.
    '';
  };

  options.providers.services = {
    backend = lib.mkOption {
      type = lib.types.enum [ "harmonix-rc" ];
    };
  };

  config = lib.mkMerge [
    (lib.mkIf config.harmonix-rc.enable {
      providers.services.backend = lib.mkDefault "harmonix-rc";
    })

    (lib.mkIf (cfg.backend == "harmonix-rc") {
      providers.services.supportedFeatures = thin.supportedFeatures;

      providers.services.pid1.hosted = thin.hostedFor cfg;

      # unit states for initctl
      providers.services.ctl.status = thin.statusFor cfg;

      providers.services.switch = thin.switchFor cfg;
    })
  ];
}
