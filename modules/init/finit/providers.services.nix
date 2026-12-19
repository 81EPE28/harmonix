{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.providers.services;

  tmpfilesReader = "${config.finit.package}/libexec/finit/tmpfiles";

  # Passed by store path so a rule change changes the task; finit only re-runs changed stanzas.
  tmpfilesRules = pkgs.writeText "tmpfiles-finix.conf" ''
    # This file is created automatically and should not be modified.
    # Please change the option ‘finit.tmpfiles.rules’ instead.

    ${lib.concatStringsSep "\n" config.finit.tmpfiles.rules}
  '';

  shutdownLib = import ../../providers/services/shutdown.nix { inherit pkgs lib; };

  stanzas =
    import ./stanzas.nix
      {
        inherit pkgs lib;
        true' = lib.getExe' config.programs.coreutils.package "true";
      }
      {
        inherit (cfg) units;
        fingerprintOf = name: cfg.switch.fingerprints.${name};
        logCommands = cfg.log.commands;
      };

  inherit (stanzas)
    bootSide
    companionOf
    conditionOf
    kindOf
    ;

  # All shutdown units run as one script: finit does not reliably run a sequence of stanzas at
  # shutdown (tests/providers/services.nix).
  shutdownScript = shutdownLib.scriptFor cfg;
in
{
  options.finit.enable = lib.mkOption {
    type = lib.types.bool;
    default = false;
    example = true;
    description = ''
      Whether to boot finit as PID 1. Sets {option}`providers.services.backend` to `finit` by
      default.
    '';
  };

  options.providers.services = {
    backend = lib.mkOption {
      type = lib.types.enum [ "finit" ];
    };
  };

  options.finit.tmpfiles = {
    rules = lib.mkOption {
      type = with lib.types; listOf str;
      default = [ ];
      example = [ "d /tmp 1777 root root 10d" ];
      description = ''
        Rules for creation, deletion and cleaning of volatile and temporary files
        automatically. See {manpage}`tmpfiles.d(5)` for the exact format.

        Only used when finit is the backend. For rules that work with any init, use
        {option}`providers.services.tmpfiles.rules`.
      '';
    };

    clean = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Whether to enable automatic cleaning of temporary files.

          :::{.note}
          You must have a scheduler backend configured with
          `providers.scheduler.backend` to utilize this option.
          :::
        '';
      };

      interval = lib.mkOption {
        type = lib.types.enum [
          "minutely"
          "5m"
          "15m"
          "30m"
          "hourly"
          "daily"
          "weekly"
          "monthly"
        ];
        description = ''
          The interval at which this task should run.

          The underlying {option}`providers.scheduler` implementation uses its scheduling features
          to choose an appropriate time to run within that interval.
        '';

        default = "daily";
      };
    };
  };

  config = lib.mkMerge [
    (lib.mkIf config.finit.enable {
      providers.services.backend = lib.mkDefault "finit";
    })

    (lib.mkIf (cfg.backend == "finit") {
      # Activation also runs in finit's finix-setup plugin, so it runs twice here. It is
      # idempotent; the plugin is to be removed.
      providers.services.pid1.exec = [ "${config.finit.package}/bin/finit" ];

      # finit mounts /sys/fs/cgroup (it manages cgroups), /dev/pts and /dev/shm itself. Its
      # /dev/mqueue is a tmpfs, not mqueue, so finix-init mounts the real one first.
      providers.services.initPaths = {
        "/sys/fs/cgroup" = null;
        "/dev/pts" = null;
        "/dev/shm" = null;
      }
      // lib.getAttrs [ "/dev/mqueue" ] (
        import ../../providers/services/init-paths.nix { inherit config; }
      );

      providers.services.pid1.shutdownCommands = {
        poweroff = "${config.finit.package}/bin/poweroff";
        reboot = "${config.finit.package}/bin/reboot";
        halt = "${config.finit.package}/bin/halt";
      };

      providers.services.supportedFeatures = {
        # finit can bound stopping (`kill`) but not starting
        startTimeout = false;
        stopTimeout = true;

        # all of them: notify and s6 natively, pidfile through `pidfile`, the rest through the
        # companion task
        readiness = [
          "fork"
          "notify"
          "s6"
          "waitFor.socket"
          "waitFor.pidfile"
          "waitFor.path"
          "waitFor.check"
        ];

        user = true;
        group = true;
        path = true;
      };

      # No user scope: finit has no per-user mode yet (as non-root, non-PID-1 it exits
      # EX_NOPERM).

      finit.services = stanzas.services;

      finit.tasks =
        stanzas.tasks
        # finit.tmpfiles.rules, named apart from the contract's `tmpfiles-setup`
        // lib.optionalAttrs (config.finit.tmpfiles.rules != [ ]) {
          tmpfiles-finit.command = "${tmpfilesReader} --create ${tmpfilesRules}";
        };

      providers.scheduler.tasks = lib.mkIf config.finit.tmpfiles.clean.enable {
        tmpfiles-clean = {
          persistent = true;
          randomDelay = true;
          interval = config.finit.tmpfiles.clean.interval;

          command = "${tmpfilesReader} --clean ${tmpfilesRules}";
        };
      };

      # The shutdown script as a HOOK_SHUTDOWN hook, which finit waits for. A `run` stanza is
      # not ordered against the power-off and can be skipped.
      environment.etc = lib.optionalAttrs (shutdownScript != null) {
        "finit/hook/sys/shutdown/providers-services-shutdown".source = shutdownScript;
      };

      # A unit is up if its companion's condition file exists in /run/finit/cond. Oneshots that
      # are up report `done`.
      providers.services.ctl.status = toString (
        pkgs.writeShellScript "finit-status" (
          lib.concatStrings (
            lib.mapAttrsToList (name: unit: ''
              if [ -e /run/finit/cond/${conditionOf name} ]; then
                printf '%s\t%s\n' ${lib.escapeShellArg name} ${
                  if kindOf unit == "oneshot" then "done" else "running"
                }
              else
                printf '%s\tstopped\n' ${lib.escapeShellArg name}
              fi
            '') bootSide
          )
        )
      );

      # `initctl reload` reconciles finit with /etc/finit.d by itself
      # (tests/finit/remain-after-exit.nix). So `list` reports nothing and both operations reload.
      providers.services.switch = {
        list = pkgs.writeShellScript "finit-list" ":";

        activate = pkgs.writeShellScript "finit-reload" ''
          ${lib.getExe' config.finit.package "initctl"} reload
        '';

        deactivate = pkgs.writeShellScript "finit-reload" ''
          ${lib.getExe' config.finit.package "initctl"} reload
        '';
      };

      assertions = lib.mapAttrsToList (name: _: {
        assertion = !(cfg.units ? ${companionOf name});
        message = ''
          providers.services.units.${companionOf name} collides with the companion task the finit
          backend emits for providers.services.units.${name}. Rename one of them.
        '';
      }) bootSide;
    })

  ];
}
