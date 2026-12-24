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
  imports = [
    ./initrd.nix
    (lib.mkRenamedOptionModule [ "harmonix-rc" ] [ "init" "harmonix-rc" ])
  ];

  options.init.harmonix-rc.enable = lib.mkOption {
    type = lib.types.bool;
    default = false;
    example = true;
    description = ''
      Whether to supervise services with harmonix-rc. Sets {option}`providers.services.backend` to
      `harmonix-rc` by default. It needs a PID 1 to run under; see {option}`providers.init.backend`.
    '';
  };

  options.init.harmonix-rc.userSupervisor.enable = lib.mkOption {
    type = lib.types.bool;
    default = false;
    example = true;
    description = ''
      Whether a harmonix-rc started by each user's session supervises that user's units. Sets
      {option}`providers.services.user.backend` to `harmonix-rc` by default.

      Works with any PID 1, independent of {option}`init.harmonix-rc.enable`.
    '';
  };

  options.init.harmonix-rc.userSupervisor.users = lib.mkOption {
    type = with lib.types; listOf str;
    default = [ ];
    example = [ "alice" ];
    description = ''
      Users whose units a harmonix-rc started by their session supervises, whatever
      {option}`providers.services.user.backend` is. Sets their
      {option}`providers.services.users.<name>.backend`, which gives each a tree.
    '';
  };

  options.providers.services = {
    backend = lib.mkOption {
      type = lib.types.enum [ "harmonix-rc" ];
    };

    # it has a per-user mode: `user.implementations.harmonix-rc` below
    user.backend = lib.mkOption {
      type = lib.types.nullOr (lib.types.enum [ "harmonix-rc" ]);
    };
  };

  config = lib.mkMerge [
    (lib.mkIf config.init.harmonix-rc.enable {
      providers.services.backend = lib.mkDefault "harmonix-rc";
    })

    (lib.mkIf config.init.harmonix-rc.userSupervisor.enable {
      providers.services.user.backend = lib.mkDefault "harmonix-rc";
    })

    {
      providers.services.user.implementations.harmonix-rc = thin.userImplementationFor cfg.users;

      providers.services.users = lib.genAttrs config.init.harmonix-rc.userSupervisor.users (_: {
        backend = lib.mkDefault "harmonix-rc";
      });

      # The user's directory, created as root at boot. The other backends define the same unit
      # for their users.
      providers.services.units = lib.mapAttrs' (
        user: _:
        lib.nameValuePair "user-services-dir--${user}" {
          description = "service directory for ${user}";
          requires = [ "tmpfiles-setup" ];
          type.oneshot.command = pkgs.writeShellScript "user-services-dir-${user}" ''
            ${lib.getExe' pkgs.coreutils "mkdir"} -p ${thin.userRoot user}
            ${lib.getExe' pkgs.coreutils "chown"} ${user} ${thin.userRoot user}
          '';
        }
      ) (cfg.user.usersOf "harmonix-rc");
    }

    (lib.mkIf (cfg.backend == "harmonix-rc") {
      providers.services.supportedFeatures = thin.supportedFeatures;

      providers.services.pid1.hosted = thin.hostedFor cfg;

      # unit states for initctl
      providers.services.ctl.status = thin.statusFor cfg;

      providers.services.switch = thin.switchFor cfg;
    })
  ];
}
