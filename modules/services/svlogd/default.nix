{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.services.svlogd;

  svlogd = lib.getExe' cfg.package "svlogd";

  # As root, it hands the unit's directory to the log account and drops to it. A unit whose
  # service manager runs its logger as the unit's own user gets svlogd as that user.
  systemLogger = pkgs.writeShellScript "svlogd-unit" ''
    # svlogd opens its working directory first, which may be one the log account cannot read
    cd /
    dir=${lib.escapeShellArg cfg.directory}/"$1"
    if [ "$(${pkgs.coreutils}/bin/id -u)" = 0 ]; then
      ${pkgs.coreutils}/bin/mkdir -p "$dir"
      ${pkgs.coreutils}/bin/chown -R log:log "$dir"
      exec ${lib.getExe' cfg.package "chpst"} -u log:log ${svlogd} ${lib.escapeShellArgs cfg.flags} "$dir"
    fi
    exec ${svlogd} ${lib.escapeShellArgs cfg.flags} "$dir"
  '';

  userLogger =
    name:
    let
      dir = "${config.users.users.${name}.home}/${cfg.userDirectory}";
    in
    pkgs.writeShellScript "svlogd-${name}" ''
      ${pkgs.coreutils}/bin/mkdir -p ${lib.escapeShellArg dir}/"$1"
      exec ${svlogd} ${lib.escapeShellArgs cfg.flags} ${lib.escapeShellArg dir}/"$1"
    '';
in
{
  options.services.svlogd = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Whether system units log with runit's [svlogd](https://smarden.org/runit/svlogd.8),
        each to its own directory under {option}`services.svlogd.directory`. Sets
        {option}`providers.logging.units.backend`, which users follow by default.
      '';
    };

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.runit;
      defaultText = lib.literalExpression "pkgs.runit";
      description = ''
        The package to use for `svlogd` and `chpst`.
      '';
    };

    flags = lib.mkOption {
      type = with lib.types; listOf str;
      default = [ "-ttt" ];
      example = [ "-t" ];
      description = ''
        The `svlogd` options before the log directory. The default adds ISO 8601 UTC
        timestamps. Rotation is set by a `config` file in each log directory; without one,
        `svlogd` keeps 10 files of up to 1 MB each. See {manpage}`svlogd(8)`.
      '';
    };

    directory = lib.mkOption {
      type = lib.types.str;
      default = "/var/log";
      description = ''
        Where each system unit's log directory goes, as `<directory>/<unit>`. They belong to the
        `log` account, which `svlogd` runs as.
      '';
    };

    users = lib.mkOption {
      type = with lib.types; listOf str;
      default = [ ];
      example = [ "alice" ];
      description = ''
        Users whose units and sessions log with `svlogd`, as themselves, to
        `<home>/<userDirectory>/<name>`: a unit's name, or the session launcher's `--log` name.
        Sets their {option}`providers.logging.users.<name>.units.backend`. Not needed for users
        who follow the system's backend.
      '';
    };

    userDirectory = lib.mkOption {
      type = lib.types.str;
      default = ".local/state/log";
      description = ''
        Where users whose backend is `svlogd` log, relative to their home.
      '';
    };
  };

  options.providers.logging.units.backend = lib.mkOption {
    type = lib.types.enum [ "svlogd" ];
  };

  config = lib.mkMerge [
    {
      providers.logging.units.implementations.svlogd = {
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
        units.backend = lib.mkDefault "svlogd";
      });
    }

    (lib.mkIf cfg.enable {
      providers.logging.units.backend = lib.mkDefault "svlogd";
    })

    (lib.mkIf (config.providers.logging.units.backend == "svlogd") {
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
