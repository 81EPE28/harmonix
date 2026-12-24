# The initrd's units: the same unit type as the system's, run by the initrd's own service
# manager until the system is mounted on /sysroot.
#
# Imported by ./default.nix, which passes the unit type.
{ unitsTypeFor }:
{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.providers.services.initrd;
  initrd = config.boot.initrd;

  kindOf = unit: lib.head (lib.attrNames unit.type);

  enabled = lib.filterAttrs (_: u: u.enable) cfg.units;

  # The store paths that `strings` name, and those that the text files among them name, as
  # initrd contents. make-initrd-ng copies only what it is given and the libraries of ELF
  # files, so a command naming a store path would otherwise find nothing there.
  contentsOf =
    name: strings:
    let
      found =
        pkgs.runCommand "initrd-${name}-paths"
          {
            text = lib.concatStringsSep "\n" strings;
            passAsFile = [ "text" ];
          }
          ''
            mkdir $out
            pattern='${builtins.storeDir}/[a-z0-9]{32}-[A-Za-z0-9+._?=-]+(/[A-Za-z0-9+._?=@%-]+)*'

            grep -ohE "$pattern" "$textPath" | sort -u > queue
            : > seen

            # text files may name more paths; follow them until nothing new turns up
            while [ -s queue ]; do
              sort -u queue seen -o seen.new
              : > next
              while read -r p; do
                grep -qxF "$p" seen && continue
                if [ -f "$p" ] && grep -Iq . "$p"; then
                  grep -ohE "$pattern" "$p" >> next || true
                fi
              done < queue
              mv seen.new seen
              sort -u next | grep -vxFf seen > queue || true
            done

            i=0
            while read -r p; do
              # a match may run past the path into its argument, e.g. `/nix/store/…-x/bin/y:`
              while [ ! -e "$p" ] && [ "$p" != "''${p%/*}" ]; do p=''${p%/*}; done
              [ -e "$p" ] || continue
              ln -s "$p" "$out/$i"
              i=$((i + 1))
            done < seen
          '';
    in
    [ { source = found; } ];
in
{
  options.providers.services.initrd = {
    backend = lib.mkOption {
      type = with lib.types; nullOr (enum [ ]);
      default =
        if config.providers.services.backend == "none" then null else config.providers.services.backend;
      defaultText = lib.literalMD "{option}`providers.services.backend`, or `null` if that is `none`";
      description = ''
        The service manager that runs {option}`providers.services.initrd.units`. Each service
        manager that can run in the initrd adds its name.
      '';
    };

    # set by the selected backend
    selfHosted = lib.mkOption {
      type = lib.types.bool;
      default = false;
      internal = true;
      description = ''
        Whether the backend is the initrd's PID 1 and switches to the system itself. Otherwise
        `harmonix-initrd` is PID 1 and runs {option}`child`.
      '';
    };

    child = lib.mkOption {
      type = with lib.types; nullOr str;
      default = null;
      internal = true;
      description = "The command `harmonix-initrd` runs as its child. Must not exit.";
    };

    stop = lib.mkOption {
      type = with lib.types; nullOr str;
      default = null;
      internal = true;
      description = "Stops every unit of {option}`child`, then returns.";
    };

    supportedFeatures.readiness = lib.mkOption {
      type = with lib.types; listOf str;
      default = [ ];
      internal = true;
      description = "As {option}`providers.services.supportedFeatures.readiness`.";
    };

    units = lib.mkOption {
      default = { };
      description = ''
        The initrd's service graph, with the same options as
        {option}`providers.services.units`. The initrd ends once every unit in
        {option}`providers.services.initrd.sysroot` is ready, so the system is mounted on
        `/sysroot`.

        Commands run with `/bin` and `/sbin` of the initramfs on `PATH`. Store paths a
        command names are copied into the initramfs, along with the store paths those name
        in turn when they are text files. A unit's `path` packages are added to
        {option}`boot.initrd.path`.

        A oneshot that fails stops the boot at the rescue shell
        ({option}`boot.initrd.emergencyAccess`).
      '';
      type = unitsTypeFor cfg.supportedFeatures.readiness;
    };

    sysroot = lib.mkOption {
      type = with lib.types; listOf str;
      default = [ ];
      description = ''
        The units that mount the system on `/sysroot`. Once all are ready, the initrd switches
        to the system.
      '';
    };

    console = lib.mkOption {
      type = with lib.types; listOf str;
      default = [ ];
      example = [ "luks" ];
      description = ''
        Units that read from the console, such as a passphrase prompt. They get the console as
        their controlling terminal.
      '';
    };

    log.command = lib.mkOption {
      type = with lib.types; nullOr (listOf str);
      default = null;
      description = ''
        As {option}`providers.services.log.command`, for the initrd's units. `null` sends
        their output to the console.
      '';
    };

    log.commands = lib.mkOption {
      type = with lib.types; attrsOf (nullOr (listOf str));
      readOnly = true;
      internal = true;
      default = lib.mapAttrs (
        name: unit:
        if unit.log && cfg.log.command != null then
          map (lib.replaceStrings [ "%n" ] [ name ]) cfg.log.command
        else
          null
      ) cfg.units;
      description = "Each unit's logger argv, or null. For the backend.";
    };

    switchCommand = lib.mkOption {
      type = lib.types.str;
      internal = true;
      description = "What the `switch-root` unit runs, set by the initrd's PID 1.";
    };

    failureCommand = lib.mkOption {
      type = lib.types.str;
      internal = true;
      description = ''
        Run with a reason when a oneshot fails, set by the initrd's PID 1. Implementations run
        `command || failureCommand 'reason'`.
      '';
    };

    lib = lib.mkOption {
      readOnly = true;
      internal = true;
      type = lib.types.raw;
      default = { inherit contentsOf; };
      description = ''
        `contentsOf name strings`: initrd contents for the store paths `strings` name. For
        the backend, on what it generates.
      '';
    };
  };

  config = lib.mkIf initrd.enable {
    providers.services.initrd.units = {
      kernel-modules = {
        description = "load the initrd's kernel modules";
        type.oneshot.command =
          if initrd.kernelModules == [ ] then
            "true"
          else
            "modprobe -a ${lib.escapeShellArgs initrd.kernelModules}";
      };

      switch-root = {
        description = "switch to the system";
        requires = cfg.sysroot;
        type.oneshot.command = cfg.switchCommand;
      };
    };

    boot.initrd.path = lib.concatMap (u: u.path) (lib.attrValues enabled);

    # writeShellScript's interpreter, which make-initrd-ng does not follow
    boot.initrd.contents = [ { source = pkgs.runtimeShell; } ];

    assertions = [
      {
        assertion = cfg.backend != null;
        message = ''
          The initrd has units but no service manager: providers.services.backend is `none`.
          Set providers.services.initrd.backend.
        '';
      }
      {
        assertion = cfg.backend == null || cfg.selfHosted || (cfg.child != null && cfg.stop != null);
        message = ''
          providers.services.initrd.backend "${toString cfg.backend}" is neither PID 1 itself nor
          runs under harmonix-initrd.
        '';
      }
    ]
    ++ lib.mapAttrsToList (name: unit: {
      assertion = unit.user == null && unit.group == null;
      message = "providers.services.initrd.units.${name}: the initrd has no users; drop `user` and `group`.";
    }) enabled
    ++ lib.mapAttrsToList (name: unit: {
      assertion = kindOf unit != "shutdown";
      message = "providers.services.initrd.units.${name}: the initrd does not shut down; it has no shutdown units.";
    }) enabled;
  };
}
