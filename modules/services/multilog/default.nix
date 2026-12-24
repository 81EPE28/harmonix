{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.services.multilog;

  multilog = lib.getExe' cfg.package "multilog";

  # As root, it hands the unit's directory to the log account and drops to it. A unit whose
  # service manager runs its logger as the unit's own user gets multilog as that user.
  systemLogger = pkgs.writeShellScript "multilog-unit" ''
    # multilog opens its working directory first, which may be one the log account cannot read
    cd /
    dir=${lib.escapeShellArg cfg.directory}/"$1"
    if [ "$(${pkgs.coreutils}/bin/id -u)" = 0 ]; then
      ${pkgs.coreutils}/bin/mkdir -p "$dir"
      ${pkgs.coreutils}/bin/chown -R log:log "$dir"
      exec ${lib.getExe' cfg.package "setuidgid"} log ${multilog} ${lib.escapeShellArgs cfg.script} "$dir"
    fi
    exec ${multilog} ${lib.escapeShellArgs cfg.script} "$dir"
  '';

  userLogger =
    name:
    let
      dir = "${config.users.users.${name}.home}/${cfg.userDirectory}";
    in
    pkgs.writeShellScript "multilog-${name}" ''
      ${pkgs.coreutils}/bin/mkdir -p ${lib.escapeShellArg dir}/"$1"
      exec ${multilog} ${lib.escapeShellArgs cfg.script} ${lib.escapeShellArg dir}/"$1"
    '';
in
{
  options.services.multilog = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Whether system units log with daemontools' [multilog](https://cr.yp.to/daemontools/multilog.html),
        each to its own directory under {option}`services.multilog.directory`. Sets
        {option}`providers.logging.units.backend`, which users follow by default.
      '';
    };

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.daemontools;
      defaultText = lib.literalExpression "pkgs.daemontools";
      description = ''
        The package to use for `multilog` and `setuidgid`.
      '';
    };

    script = lib.mkOption {
      type = with lib.types; listOf str;
      default = [
        "t"
        "s1000000"
        "n20"
      ];
      example = [
        "t"
        "s4000000"
        "n5"
      ];
      description = ''
        The `multilog` actions before the log directory. The default adds TAI64N timestamps and
        keeps 20 files of up to 1 MB each per log. See {manpage}`multilog(8)`.
      '';
    };

    directory = lib.mkOption {
      type = lib.types.str;
      default = "/var/log";
      description = ''
        Where each system unit's log directory goes, as `<directory>/<unit>`. They belong to the
        `log` account, which `multilog` runs as.
      '';
    };

    users = lib.mkOption {
      type = with lib.types; listOf str;
      default = [ ];
      example = [ "alice" ];
      description = ''
        Users whose units and sessions log with `multilog`, as themselves, to
        `<home>/<userDirectory>/<name>`: a unit's name, or the session launcher's `--log` name.
        Sets their {option}`providers.logging.users.<name>.units.backend`. Not needed for users
        who follow the system's backend.
      '';
    };

    userDirectory = lib.mkOption {
      type = lib.types.str;
      default = ".local/state/log";
      description = ''
        Where users whose backend is `multilog` log, relative to their home.
      '';
    };
  };

  options.providers.logging.units.backend = lib.mkOption {
    type = lib.types.enum [ "multilog" ];
  };

  config = lib.mkMerge [
    {
      providers.logging.units.implementations.multilog = {
        system = [
          "${systemLogger}"
          "%n"
        ];
        user = name: [
          "${userLogger name}"
          "%n"
        ];
      };

      providers.logging.users = lib.genAttrs cfg.users (_: {
        units.backend = lib.mkDefault "multilog";
      });
    }

    (lib.mkIf cfg.enable {
      providers.logging.units.backend = lib.mkDefault "multilog";
    })

    (lib.mkIf (config.providers.logging.units.backend == "multilog") {
      users.users.log = {
        description = "logging";
        group = "log";
        home = "/var/empty";
        isSystemUser = true;
      };

      users.groups.log = { };
    })
  ];
}
