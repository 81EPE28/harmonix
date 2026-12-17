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

  # Every runlevel except 0, 6 and S. finit waits for all tasks in S before entering the
  # runlevel, which would add a barrier the graph did not ask for.
  bootRunlevels = "12345789";

  # run by companions with nothing to wait for, and by chain links
  true' = lib.getExe' config.programs.coreutils.package "true";

  # finit conditions are live: when one drops, finit stops what depends on it. The contract's
  # edges only gate starting. So every unit gets a companion task that latches its readiness
  # once, and dependants condition on the companion. A companion's success does not drop when
  # its trigger does (tests/providers/services.nix checks this).
  companionOf = name: "${name}-started";

  conditionOf = name: "task/${companionOf name}/success";

  kindOf = unit: lib.head (lib.attrNames unit.type);
  variantOf = unit: unit.type.${kindOf unit};

  # the condition a companion waits for
  readyConditionOf =
    name:
    if kindOf cfg.units.${name} == "service" then "service/${name}/ready" else "task/${name}/success";

  # finit drops a condition list longer than 192 bytes (MAX_COND_LEN), and the unit then
  # starts immediately. Longer lists become a chain of `true` tasks, each waiting for some
  # conditions and the previous link; the unit waits for the last link.
  condLimit = 192;

  taskCondition = name: "task/${name}/success";

  fitsCondition = conds: lib.stringLength (lib.concatStringsSep "," conds) <= condLimit;

  linkName = name: i: "${name}-wait${toString i}";

  # greedy: fill a link until the next condition would not fit, then start another
  chunkConditions =
    budget: conds:
    lib.foldl (
      acc: cond:
      let
        candidate = (if acc == [ ] then [ ] else lib.last acc) ++ [ cond ];
      in
      if acc != [ ] && lib.stringLength (lib.concatStringsSep "," candidate) <= budget then
        lib.init acc ++ [ candidate ]
      else
        acc ++ [ [ cond ] ]
    ) [ ] conds;

  chainFor =
    name: unit:
    let
      conds = map conditionOf unit.requires;

      # leave room for the previous link's condition
      budget = condLimit - (lib.stringLength (taskCondition (linkName name 99)) + 1);
      chunks = chunkConditions budget conds;
      last = lib.length chunks - 1;
    in
    if fitsCondition conds then
      {
        conditions = conds;
        links = { };
      }
    else
      {
        conditions = [ (taskCondition (linkName name last)) ];

        links = lib.listToAttrs (
          lib.imap0 (
            i: chunk:
            lib.nameValuePair (linkName name i) {
              description = "${name} prerequisites, part ${toString (i + 1)} of ${toString (last + 1)}";
              runlevel = bootRunlevels;
              command = true';
              remain-after-exit = true;
              conditions = chunk ++ lib.optional (i > 0) (taskCondition (linkName name (i - 1)));
            }
          ) chunks
        );
      };

  common =
    name: unit:
    {
      inherit (unit) description;

      runlevel = bootRunlevels;
      inherit (chainFor name unit) conditions;
      inherit (unit) environment;

      # The fingerprint, written into the stanza file as a comment, so the file changes
      # whenever the unit does. finit restarts units whose file changed.
      reload-triggers = [ "fingerprint: ${cfg.switch.fingerprints.${name}}" ];
    }
    // lib.optionalAttrs (unit.path != [ ]) { inherit (unit) path; }
    // lib.optionalAttrs (unit.user != null) { inherit (unit) user; }
    // lib.optionalAttrs (unit.group != null) { inherit (unit) group; };

  readinessLib = import ../../providers/services/readiness.nix {
    inherit pkgs lib;
  };
  shutdownLib = import ../../providers/services/shutdown.nix { inherit pkgs lib; };

  readinessOf = unit: lib.head (lib.attrNames (variantOf unit).readiness);
  waitKindOf = unit: lib.head (lib.attrNames (variantOf unit).readiness.waitFor);

  # null unless readiness is waitFor
  waitKindOf' =
    unit: if kindOf unit == "service" && readinessOf unit == "waitFor" then waitKindOf unit else null;

  notify = {
    fork = "none";
    notify = "systemd";
    s6 = "s6";

    # the companion does the waiting (finit handles pidfile itself)
    waitFor = "none";
  };

  # The command, or a wrapper that pipes stdout and stderr to the unit's logger, then execs it
  # with any extra arguments, so the command stays the main process.
  logged =
    name: command:
    let
      argv = cfg.log.commands.${name};
    in
    if argv == null then
      command
    else
      toString (
        pkgs.writeShellScript "${name}-logged" ''
          exec > >(exec ${lib.escapeShellArgs argv}) 2>&1
          exec ${command} "$@"
        ''
      );

  mkService =
    name: unit:
    let
      svc = variantOf unit;
      ready = lib.head (lib.attrNames svc.readiness);
    in
    common name unit
    // {
      # s6 readiness: finit substitutes `%n` with the descriptor
      command =
        logged name svc.command
        + lib.optionalString (
          ready == "s6" && svc.readiness.s6.flag != null
        ) " ${svc.readiness.s6.flag} %n";

      notify = notify.${ready};
    }
    # A forking daemon. `pidfile`, not `pidfile-create`, which would have finit create the file
    # itself and report ready at once.
    // lib.optionalAttrs (ready == "waitFor" && waitKindOf unit == "pidfile") {
      type = "forking";
      pidfile = svc.readiness.waitFor.pidfile.file;
    }
    // lib.optionalAttrs (svc.stopTimeout != null) { stop-timeout = svc.stopTimeout; };

  mkTask =
    name: unit:
    common name unit
    // {
      command = logged name (variantOf unit).command;
      remain-after-exit = true;
    };

  # All shutdown units run as one script: finit does not reliably run a sequence of stanzas at
  # shutdown (tests/providers/services.nix).
  shutdownScript = shutdownLib.scriptFor cfg;

  # A unit's companion (see companionOf). It also runs the wait for waitFor kinds finit cannot
  # observe; otherwise its command is `true`.
  mkCompanion =
    name: unit:
    let
      wait =
        if kindOf unit == "service" then readinessLib.scriptFor name (variantOf unit).readiness else null;
    in
    {
      description = "${name} has started";

      runlevel = bootRunlevels;
      conditions = [ (readyConditionOf name) ];
      command = if wait == null || waitKindOf' unit == "pidfile" then true' else wait;
      remain-after-exit = true;
    };

  isService = _: unit: kindOf unit == "service";

  bootSide = shutdownLib.bootSideOf cfg.units;

  services = lib.filterAttrs isService bootSide;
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

      finit.services = lib.mapAttrs mkService services;

      finit.tasks =
        lib.mapAttrs mkTask (lib.filterAttrs (n: u: !(isService n u)) bootSide)
        // lib.mapAttrs' (name: unit: lib.nameValuePair (companionOf name) (mkCompanion name unit)) bootSide

        # chain links; see condLimit
        // lib.foldl (acc: name: acc // (chainFor name bootSide.${name}).links) { } (lib.attrNames bootSide)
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
