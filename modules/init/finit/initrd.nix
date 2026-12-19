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

  finit = config.finit.package;

  # Says why, then opens the rescue tty, or reboots without access.
  rescue = pkgs.writeScript "finit-initrd-rescue" ''
    #!/bin/sh
    exec >/dev/console 2>&1
    echo
    echo "finit: $*"
    ${
      if grantAccess then
        ''
          echo "to diagnose:  initctl status; initctl cond dump"
          echo "to continue:  mount the system on /sysroot, then: initctl switch-root /sysroot <init>"
          echo "to reboot:    reboot -f"
          initctl cond set rescue
          # finit starts the rescue tty only when it next steps its services; reload makes it step
          initctl reload
          # the unit has failed: what requires it must not start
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

  commands = map (s: s.command) (lib.attrValues stanzas.services ++ lib.attrValues stanzas.tasks);
in
{
  config = lib.mkMerge [
    {
      providers.services.initrd.implementations.finit = {
        supportedFeatures.readiness = [
          "fork"
          "notify"
          "s6"
          "waitFor.socket"
          "waitFor.pidfile"
          "waitFor.path"
          "waitFor.check"
        ];
        inits = [ "self" ];
      };
    }

    (lib.mkIf (config.boot.initrd.enable && cfg.backend == "finit") {
      providers.services.initrd = {
        switchCommand = toString switchRoot;
        failureCommand = toString rescue;
      };

      boot.initrd = {
        # finit's own binaries (initctl, reboot) on the initramfs PATH
        path = [ finit ];

        finit.settings = {
          runlevel = 1;
          readiness = "none";
          environment.PATH = "/bin:/sbin";
        };

        finit.run.setup-stdio = {
          priority = 100;
          script = ''
            ln -sfn /proc/self/fd    /dev/fd
            ln -sfn /proc/self/fd/0  /dev/stdin
            ln -sfn /proc/self/fd/1  /dev/stdout
            ln -sfn /proc/self/fd/2  /dev/stderr
          '';
        };

        finit.services = stanzas.services;
        # finit gives a task the console as its controlling terminal only when asked
        finit.tasks =
          stanzas.tasks
          // lib.genAttrs (lib.filter (n: stanzas.tasks ? ${n}) cfg.console) (
            n: stanzas.tasks.${n} // { tty = "@console"; }
          );

        finit.ttys.rescue = {
          runlevel = "1";
          device = "@console";
          conditions = "usr/rescue";
          rescue = true;
        };

        contents = [
          {
            target = "/init";
            source = "${finit}/bin/finit";
          }
          {
            target = "/etc/tmpfiles.d/finix.conf";
            source = pkgs.writeText "finix.conf" ''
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
        ++ cfg.lib.contentsOf "finit" commands;
      };
    })
  ];
}
