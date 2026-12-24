# A providers.init implementation backed by runit's PID 1. Stage 2 runs the service manager;
# stage 3 stops it, ends what is left and reboots.
#
# It runs any service manager that offers providers.services.pid1.hosted. harmonix-rc is imported
# with it and is the default; the runit backend defaults to this init.
{
  config,
  pkgs,
  lib,
  ...
}:
let
  rc = import ../../providers/init/hosted.nix { inherit config pkgs lib; };

  runitInit = "${pkgs.runit}/bin/runit-init";
in
{
  imports = [ ../harmonix-rc ];

  options.init.runit-init.enable = lib.mkOption {
    type = lib.types.bool;
    default = false;
    example = true;
    description = ''
      Whether to boot runit as PID 1, running the service manager as its stage 2. Sets
      {option}`providers.init.backend` to `runit-init`, and
      {option}`providers.services.backend` to `harmonix-rc`, by default.
    '';
  };

  options.providers.init.backend = lib.mkOption {
    type = lib.types.enum [ "runit-init" ];
  };

  config = lib.mkMerge [
    (lib.mkIf config.init.runit-init.enable {
      providers.init.backend = lib.mkDefault "runit-init";
      # below mkDefault, so another service manager's `enable` wins
      providers.services.backend = lib.mkOverride 1100 "harmonix-rc";
    })

    (lib.mkIf (config.providers.init.backend == "runit-init") {
      assertions = [ rc.assertion ];

      providers.init.exec = [ runitInit ];

      # runit mounts nothing itself
      providers.services.initPaths = lib.getAttrs [
        "/sys/fs/cgroup"
        "/dev/pts"
        "/dev/shm"
        "/dev/mqueue"
      ] (import ../../providers/services/init-paths.nix { inherit config; });

      # `runit-init 0|6` writes /etc/runit/stopit and reboot, then signals PID 1. runit cannot
      # halt without powering off, so halt is poweroff.
      providers.init.shutdownCommands =
        let
          command =
            arg:
            toString (
              pkgs.writeShellScript "runit-init-${arg}" ''
                exec ${runitInit} ${arg}
              ''
            );
        in
        {
          poweroff = command "0";
          halt = command "0";
          reboot = command "6";
        };

      environment.etc = {
        # harmonix-init has already set the system up
        "runit/1".source = pkgs.writeShellScript "runit-init-stage-1" "";

        # runit gives stage 2 five seconds after TERM, then kills it. So exit at once and leave
        # the service manager running for stage 3 to stop.
        "runit/2".source = pkgs.writeShellScript "runit-init-stage-2" ''
          ${rc.hosted.child} &
          child=$!
          trap 'exit 0' TERM
          while kill -0 $child 2>/dev/null; do
            wait $child
          done
        '';

        # `runit-init 6` makes /etc/runit/reboot executable; `runit-init 0` clears it
        "runit/3".source = pkgs.writeShellScript "runit-init-stage-3" ''
          if [ -x /etc/runit/reboot ]; then
            exec ${rc.rcshutdown} reboot
          fi
          exec ${rc.rcshutdown} poweroff
        '';
      };
    })
  ];
}
