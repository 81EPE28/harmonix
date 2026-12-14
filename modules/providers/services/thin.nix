# Shared by the sinit and nxinit backends, which both delegate supervision to finix-rc
# (pkgs/finix-rc).
#
# Builds the JSON manifest finix-rc reads, its entry points, switch commands and feature set.
# Per-backend details (package, signals, Ctrl-Alt-Del) stay in each module.
{
  pkgs,
  lib,
}:
let
  readinessLib = import ./readiness.nix { inherit pkgs lib; };
  shutdownLib = import ./shutdown.nix { inherit pkgs lib; };

  finixRc = lib.getExe (pkgs.callPackage ../../../pkgs/finix-rc { });

  kindOf = unit: lib.head (lib.attrNames unit.type);
  variantOf = unit: unit.type.${kindOf unit};
in
rec {
  # Runtime state. Its layout is read by switch and `ctl status`; see pkgs/finix-rc/src/latch.rs.
  latchDir = "/run/providers-services";

  # The manifest. The graph is resolved here, so nothing is ordered at boot.
  manifestFor =
    cfg:
    let
      # shutdown units run from `shutdown_command` instead
      enabled = shutdownLib.bootSideOf cfg.units;

      unitJson =
        name: unit:
        let
          kind = kindOf unit;
          v = variantOf unit;
        in
        {
          fingerprint = cfg.switch.fingerprints.${name};
          inherit (unit) requires;
          inherit kind;
          inherit (v) command;
          inherit (unit) user group;

          # makeBinPath split into a list, so it matches the other backends
          path = lib.filter (s: s != "") (lib.splitString ":" (lib.makeBinPath unit.path));

          inherit (unit) environment;

          # null means `fork`. `notify` and `s6` are refused for these backends.
          readiness_command = if kind == "service" then readinessLib.scriptFor name v.readiness else null;
        };
    in
    pkgs.writeText "finix-rc-manifest.json" (
      builtins.toJSON {
        latch_dir = latchDir;

        # runs unit commands, which are command lines
        shell = lib.getExe pkgs.bash;

        # drops privileges for `user`/`group`, including supplementary groups
        chpst = lib.getExe' pkgs.runit "chpst";

        shutdown_command = shutdownLib.scriptFor cfg;

        units = lib.mapAttrs unitJson enabled;
      }
    );

  # Both inits run a fixed rc.init and rc.shutdown path with no arguments, so these wrappers
  # supply the manifest. rc.shutdown receives `reboot` or `poweroff` as $1.
  entryPointsFor = cfg: rec {
    manifest = manifestFor cfg;

    rcinit = pkgs.writeShellScript "rc.init" ''
      exec ${finixRc} init ${manifest}
    '';

    rcshutdown = pkgs.writeShellScript "rc.shutdown" ''
      exec ${finixRc} shutdown ${manifest} "$1"
    '';
  };

  switchFor =
    cfg:
    let
      manifest = manifestFor cfg;
    in
    {
      list = pkgs.writeShellScript "finix-rc-list" ''
        exec ${finixRc} list ${manifest}
      '';

      activate = pkgs.writeShellScript "finix-rc-activate" ''
        exec ${finixRc} activate ${manifest}
      '';

      deactivate = pkgs.writeShellScript "finix-rc-deactivate" ''
        exec ${finixRc} deactivate ${manifest}
      '';
    };

  statusFor = cfg: "${finixRc} status ${manifestFor cfg}";

  # what finix-rc supports
  supportedFeatures = {
    # stopping is TERM then KILL on a fixed schedule
    startTimeout = false;
    stopTimeout = false;

    # no pidfile: the respawn loop would restart a forking daemon forever
    readiness = [
      "fork"
      "waitFor.socket"
      "waitFor.path"
      "waitFor.check"
    ];

    user = true;
    group = true;
    path = true;
  };
}
