{
  config,
  options,
  lib,
  ...
}:
let
  cfg = config.providers.logging;
  argv = with lib.types; listOf str;
in
{
  options.providers.logging = {
    syslog.backend = lib.mkOption {
      type = lib.types.enum [ "none" ];
      default = "none";
      description = ''
        The module that owns `/dev/log`. It provides the `syslogd` unit, ready once `/dev/log`
        accepts messages.
      '';
    };

    units = {
      backend = lib.mkOption {
        type = lib.types.enum [ "none" ];
        default = "none";
        description = ''
          The module that logs system units' output: it sets
          {option}`providers.services.log.command`. Users follow it unless
          {option}`providers.logging.users.<name>.units.backend` says otherwise.
        '';
      };

      implementations = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule {
            options.system = lib.mkOption {
              type = argv;
              description = "The logger for system units. `%n` is the unit's name.";
            };

            options.user = lib.mkOption {
              type = lib.types.functionTo argv;
              description = ''
                The logger for a user's units and sessions, given the user's name. It runs as
                that user. `%n` is the unit's or session's name.
              '';
            };

            options.toSyslog = lib.mkOption {
              type = lib.types.bool;
              default = false;
              description = "Whether the logger sends units' output to syslog.";
            };
          }
        );
        default = { };
        internal = true;
        description = "Each unit logging backend's loggers, by backend name. For implementations.";
      };
    };

    users = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.submodule {
          options.units.backend = lib.mkOption {
            inherit (options.providers.logging.units.backend) type;
            default = cfg.units.backend;
            defaultText = lib.literalExpression "config.providers.logging.units.backend";
            description = ''
              The module that logs this user's units and sessions, as this user: it sets
              {option}`providers.services.users.<name>.log.command`.
            '';
          };
        }
      );
      default = { };
      description = ''
        Per-user logging. A user without an entry follows
        {option}`providers.logging.units.backend`.
      '';
    };

    lib.userCommand = lib.mkOption {
      type = lib.types.functionTo (lib.types.nullOr argv);
      readOnly = true;
      internal = true;
      default =
        name:
        let
          backend = (cfg.users.${name} or { units.backend = cfg.units.backend; }).units.backend;
        in
        if backend == "none" then null else cfg.units.implementations.${backend}.user name;
      description = "A user's logger argv, or null. For providers.services.users.";
    };

    lib.unitsToSyslog = lib.mkOption {
      type = lib.types.bool;
      readOnly = true;
      internal = true;
      default = cfg.units.backend != "none" && cfg.units.implementations.${cfg.units.backend}.toSyslog;
      description = ''
        Whether system units log to syslog. A syslog daemon that prints its messages must not
        log its own output then, or each message comes back to it.
      '';
    };
  };

  config = {
    assertions = [
      {
        assertion = cfg.syslog.backend == "none" || config.providers.services.units ? syslogd;
        message = ''
          providers.logging.syslog.backend is `${cfg.syslog.backend}`, which defines no `syslogd`
          unit.
        '';
      }
    ];

    providers.services.log.command = lib.mkIf (cfg.units.backend != "none") (
      lib.mkDefault cfg.units.implementations.${cfg.units.backend}.system
    );
  };
}
