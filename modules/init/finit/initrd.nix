# finit in the initrd: PID 1 itself, running providers.services.initrd.units.
{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.providers.services.initrd;
  emergencyAccess = config.boot.initrd.emergencyAccess;
  grantAccess = emergencyAccess == true || lib.isString emergencyAccess;

  finit = import ./package.nix { inherit config pkgs lib; };

  render = import ./render.nix { inherit pkgs lib; };

  # Says why, then opens a shell on the console in the failed unit itself, or reboots without
  # access. The unit fails once the shell is left, so what requires it does not start.
  rescue = pkgs.writeScript "finit-initrd-rescue" ''
    #!/bin/sh
    exec </dev/console >/dev/console 2>&1
    echo
    echo "finit: $*"
    ${
      if grantAccess then
        ''
          echo "to diagnose:  initctl status"
          echo "to continue:  mount the system on /sysroot, then: initctl switch-root /sysroot <init>"
          echo "to reboot:    reboot -f"
          ${if lib.isString emergencyAccess then "sulogin /dev/console" else "sh -i"}
          exit 1
        ''
      else
        ''
          echo "the rescue shell is disabled (boot.initrd.emergencyAccess)"
          echo "rebooting in 10s"
          sleep 10
          exec reboot -f
        ''
    }
  '';

  switchRoot = pkgs.writeScript "finit-initrd-switch-root" ''
    #!/bin/sh
    # init= from the kernel command line
    init=/init
    for o in $(cat /proc/cmdline); do
      case $o in
        init=*) init=''${o#init=} ;;
      esac
    done

    if ! mountpoint -q /sysroot; then
      exec ${rescue} "nothing is mounted on /sysroot"
    fi
    if [ ! -x "/sysroot$init" ]; then
      exec ${rescue} "/sysroot$init does not exist; is init= right?"
    fi

    exec initctl switch-root /sysroot "$init"
  '';

  # the initramfs has no store paths for `path`: its packages are on the initramfs PATH
  stanzas =
    import ./stanzas.nix
      {
        inherit pkgs lib;
        true' = "/bin/true";
      }
      {
        units = lib.mapAttrs (_: unit: unit // { path = [ ]; }) cfg.units;
        logCommands = cfg.log.commands;

        # finit runs a command as an argv, not through a shell
        commandOf =
          name: kind: command:
          if kind == "oneshot" then
            toString (
              pkgs.writeScript "${name}-or-rescue" ''
                #!/bin/sh
                ${command} || exec ${cfg.failureCommand} ${lib.escapeShellArg "${name} failed"}
              ''
            )
          else
            command;
      };

  # paths under /etc, mapped to their files
  files = {
    "finit.conf" = render.conf {
      runlevel = 1;
      readiness = "none";
      environment.PATH = "/bin:/sbin";
    };
  }
  // render.files {
    inherit (stanzas) services;

    # finit gives a task the console as its controlling terminal only when asked
    tasks =
      stanzas.tasks
      // lib.genAttrs (lib.filter (n: stanzas.tasks ? ${n}) cfg.console) (
        n: stanzas.tasks.${n} // { tty = "@console"; }
      );

    run.setup-stdio = {
      priority = 100;
      runlevel = "S";
      command = toString (
        pkgs.writeScript "setup-stdio" ''
          #!/bin/sh
          set -eu
          ln -sfn /proc/self/fd    /dev/fd
          ln -sfn /proc/self/fd/0  /dev/stdin
          ln -sfn /proc/self/fd/1  /dev/stdout
          ln -sfn /proc/self/fd/2  /dev/stderr
        ''
      );
    };
  };
in
{
  options.providers.services.initrd.backend = lib.mkOption {
    type = with lib.types; nullOr (enum [ "finit" ]);
  };

  config = lib.mkMerge [
    # not only with the initrd enabled: the units' type reads it
    (lib.mkIf (cfg.backend == "finit") {
      providers.services.initrd = {
        selfHosted = true;
        supportedFeatures.readiness = [
          "fork"
          "notify"
          "s6"
          "waitFor.socket"
          "waitFor.pidfile"
          "waitFor.path"
          "waitFor.check"
        ];
      };
    })

    (lib.mkIf (config.boot.initrd.enable && cfg.backend == "finit") {
      providers.services.initrd = {
        switchCommand = toString switchRoot;
        failureCommand = toString rescue;
      };

      boot.initrd = {
        # finit's own binaries (initctl, reboot) on the initramfs PATH
        path = [ finit ];

        contents = [
          {
            target = "/init";
            source = "${finit}/bin/finit";
          }
          {
            target = "/etc/tmpfiles.d/harmonix.conf";
            source = pkgs.writeText "harmonix.conf" ''
              d /sysroot
              d /tmp
            '';
          }
          {
            target = "/etc/fstab";
            source = pkgs.writeText "fstab" ''
              tmpfs /run tmpfs mode=0755,nodev,nosuid,X-mount.mkdir 0 0
            '';
          }
          { source = "${finit}/libexec"; }
          { source = "${finit}/lib/finit/plugins/bootmisc.so"; }
          { source = "${finit}/lib/finit/plugins/pidfile.so"; }
          { source = "${finit}/lib/finit/rescue.conf"; }
          { source = "${finit}/lib/finit/tmpfiles.d"; }
        ]
        # keeps plymouth running across the switch to the real system
        ++ lib.optionals (config.programs.plymouth.enable or false) [
          { source = "${finit}/lib/finit/plugins/plymouth.so"; }
        ]
        ++ lib.mapAttrsToList (name: source: {
          target = "/etc/${name}";
          inherit source;
        }) files
        # what the stanzas run
        ++ cfg.lib.contentsOf "finit" (map toString (lib.attrValues files));
      };
    })
  ];
}
