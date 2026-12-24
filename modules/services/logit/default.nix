{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.services.logit;
  logging = config.providers.logging;

  command = [
    "${cfg.package}/libexec/finit/logit"
    "-t"
    "%n"
  ];

  usedBy =
    lib.optional (logging.units.backend == "logit") "system units"
    ++ lib.mapAttrsToList (name: _: name) (
      lib.filterAttrs (_: u: u.units.backend == "logit") logging.users
    );
in
{
  options.services.logit = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Whether system units log to syslog with finit's `logit`, each line tagged with the unit's
        name. It works with any service manager. Sets {option}`providers.logging.units.backend`,
        which users follow by default.
      '';
    };

    package = lib.mkOption {
      type = lib.types.package;
      default = import ../../init/finit/package.nix { inherit config pkgs lib; };
      defaultText = lib.literalMD "finit, as the finit backend runs it";
      description = ''
        The package that provides `logit`.
      '';
    };

    users = lib.mkOption {
      type = with lib.types; listOf str;
      default = [ ];
      example = [ "alice" ];
      description = ''
        Users whose units and sessions log to syslog with `logit`, as themselves. Sets their
        {option}`providers.logging.users.<name>.units.backend`. Not needed for users who follow
        the system's backend.
      '';
    };
  };

  options.providers.logging.units.backend = lib.mkOption {
    type = lib.types.enum [ "logit" ];
  };

  config = lib.mkMerge [
    {
      providers.logging.units.implementations.logit = {
        system = command;
        user = _: command;
        toSyslog = true;
      };

      providers.logging.users = lib.genAttrs cfg.users (_: {
        units.backend = lib.mkDefault "logit";
      });

      assertions = [
        {
          assertion = usedBy == [ ] || logging.syslog.backend != "none";
          message = ''
            logit logs to syslog, and providers.logging.syslog.backend is `none`: enable a syslog
            daemon such as services.sysklogd. Used by: ${lib.concatStringsSep ", " usedBy}.
          '';
        }
      ];
    }

    (lib.mkIf cfg.enable {
      providers.logging.units.backend = lib.mkDefault "logit";
    })
  ];
}
