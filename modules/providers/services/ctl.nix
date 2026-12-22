# `initctl`: one command to inspect and control units on any backend, including user trees
# (pkgs/harmonix-ctl).
#
# Installed with hiPrio so it wins over backends' own `initctl`.
{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.providers.services;
  sw = cfg.switch;

  # shutdown units have no process to control
  enabled = (import ./shutdown.nix { inherit pkgs lib; }).bootSideOf cfg.units;
  userTrees = lib.filterAttrs (_: t: t.units != { }) cfg.users;

  # a user's command from their implementation's `ctl` or `status`, or null
  implField =
    user: field:
    let
      f = (cfg.user.implementationOf user).${field} or null;
    in
    if f == null then null else f user;

  # the system tree needs the switch operations and a status command; user trees need ctl/status
  supported =
    sw.supported
    && cfg.ctl.status != null
    && lib.all (user: cfg.user.ctl user != null && cfg.user.status user != null) (
      lib.attrNames userTrees
    );

  # Which tree owns each unit name, known at build time. A name in two trees is reported as
  # ambiguous.
  index =
    map (n: {
      tree = "system";
      unit = n;
    }) (lib.attrNames enabled)
    ++ lib.concatLists (
      lib.mapAttrsToList (
        user: tree:
        map (n: {
          tree = user;
          unit = n;
        }) (lib.attrNames tree.units)
      ) userTrees
    );

  # The commands initctl runs, as filled in by the backend's options below.
  manifest = pkgs.writeText "initctl-manifest.json" (
    builtins.toJSON {
      shell = lib.getExe pkgs.bash;

      inherit index;

      system = {
        status = cfg.ctl.status;
        activate = toString sw.activate;
        deactivate = toString sw.deactivate;
      };

      users = lib.mapAttrs (user: _: {
        ctl = cfg.user.ctl user;
        status = cfg.user.status user;
      }) userTrees;

      shutdown = {
        reboot = config.providers.init.shutdownCommands.reboot or null;
        poweroff = config.providers.init.shutdownCommands.poweroff or null;
        halt = config.providers.init.shutdownCommands.halt or null;
      };
    }
  );

  # Binds the generic binary to this generation's manifest. A binary wrapper, not a shell
  # script.
  initctl = pkgs.runCommand "initctl" { nativeBuildInputs = [ pkgs.makeBinaryWrapper ]; } ''
    mkdir -p $out/bin
    makeWrapper ${lib.getExe (pkgs.callPackage ../../../pkgs/harmonix-ctl { })} $out/bin/initctl \
      --add-flags ${manifest}
  '';
in
{
  options.providers.services = {
    ctl.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      example = false;
      description = ''
        Whether to install `initctl` for inspecting and controlling units, where the
        implementation supports it.

        When off, each implementation's own tool is used instead.
      '';
    };

    ctl.status = lib.mkOption {
      type = with lib.types; nullOr str;
      default = null;
      internal = true;
      description = ''
        A command printing each system unit as `name<TAB>state`, one per line.

        The state must be one of `running`, `done` (a finished oneshot), `stopped` or
        `unknown`. Implementations map their own states onto these.

        Null if the implementation cannot report state; `initctl` is then not installed.
      '';
    };

    user.status = lib.mkOption {
      type = with lib.types; functionTo (nullOr str);
      readOnly = true;
      internal = true;
      default = user: implField user "status";
      description = ''
        Given a user, a command printing that user's units in the format of
        {option}`providers.services.ctl.status`, or null. From the user's implementation.
      '';
    };

    user.ctl = lib.mkOption {
      type = with lib.types; functionTo (nullOr str);
      readOnly = true;
      internal = true;
      default = user: implField user "ctl";
      description = ''
        Given a user, the command that controls that user's tree, or null. It takes a subcommand
        and a unit name, as `dinitctl` does. From the user's implementation.
      '';
    };
  };

  config = lib.mkIf cfg.ctl.enable {
    environment.systemPackages = lib.mkIf supported [ (lib.hiPrio initctl) ];

    warnings = lib.optional (cfg.backend != "none" && cfg.units != { } && !supported) ''
      the ${cfg.backend} services provider does not report unit state, so `initctl` is not
      installed - inspecting units needs that implementation's own tool.
    '';
  };
}
