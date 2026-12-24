{
  config,
  options,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.services.socklog;
in
{
  options.services.socklog = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Whether to run [socklog](https://smarden.org/socklog/) as the syslog daemon. It prints
        what programs send to `/dev/log`, so the messages go wherever the `syslogd` unit's output
        goes, for example through `services.svlogd`. It runs as the `log` account.
      '';
    };

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.socklog;
      defaultText = lib.literalExpression "pkgs.socklog";
      description = ''
        The package to use for `socklog`.
      '';
    };
  };

  options.providers.logging.syslog.backend = lib.mkOption {
    type = lib.types.enum [ "socklog" ];
  };

  config = lib.mkIf cfg.enable (
    # sysklogd provides `syslogd` too. Off where its module is imported, as rsyslog does, and no
    # error where it is not.
    lib.optionalAttrs (options.services ? sysklogd) { services.sysklogd.enable = false; }
    // {
      providers.logging.syslog.backend = "socklog";

      providers.services.units.syslogd = {
        description = "system logging daemon";

        type.service = {
          # binds /dev/log as root, then drops to the $UID and $GID chpst sets
          command = "${lib.getExe' pkgs.runit "chpst"} -U log ${lib.getExe' cfg.package "socklog"} unix /dev/log";

          # ready once it listens on /dev/log. A datagram socket, so the path, not a connect.
          readiness.waitFor.path.path = "/dev/log";
        };

        # its output is the syslog messages, so it is logged like any unit's - unless units log
        # to syslog, which would send each message back to itself
        log = !config.providers.logging.lib.unitsToSyslog;

        # The unit is `syslogd`, as for the other syslog daemons, so enabling two conflicts. The
        # device manager first, for /dev.
        requires = config.providers.devices.lib.upTo "coldplugged";
      };

      users.users.log = {
        description = "logging";
        group = "log";
        home = "/var/empty";
        isSystemUser = true;
      };

      users.groups.log = { };
    }
  );
}
