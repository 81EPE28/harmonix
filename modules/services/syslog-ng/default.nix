{
  config,
  options,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.services.syslog-ng;

  stateDir = "/var/lib/syslog-ng";

  configFile = pkgs.writeText "syslog-ng.conf" ''
    @version: ${lib.versions.majorMinor cfg.package.version}
    @include "scl.conf"

    source s_local {
      unix-dgram("/dev/log");
      file("/dev/kmsg" program-override("kernel") flags(kernel));
      internal();
    };

    destination d_messages {
      file("/var/log/messages");
    };

    log {
      source(s_local);
      destination(d_messages);
    };

    ${cfg.extraConfig}
  '';
in
{
  options.services.syslog-ng = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Whether to run [syslog-ng](https://www.syslog-ng.com/) as the syslog daemon. It
        reads `/dev/log` and the kernel's messages, the source `s_local`, into
        `/var/log/messages`.
      '';
    };

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.syslogng;
      defaultText = lib.literalExpression "pkgs.syslogng";
      description = ''
        The package to use for `syslog-ng`.
      '';
    };

    extraConfig = lib.mkOption {
      type = lib.types.lines;
      default = "";
      example = ''
        destination d_units { file("/var/log/units"); };
        log { source(s_local); destination(d_units); };
      '';
      description = ''
        Additional `syslog-ng.conf` configuration. See
        [the syslog-ng documentation](https://syslog-ng.github.io/).
      '';
    };

  };

  options.providers.logging.syslog.backend = lib.mkOption {
    type = lib.types.enum [ "syslog-ng" ];
  };

  config = lib.mkIf cfg.enable (
    # sysklogd provides `syslogd` too. Off where its module is imported, as rsyslog does, and no
    # error where it is not.
    lib.optionalAttrs (options.services ? sysklogd) { services.sysklogd.enable = false; }
    // {
      providers.logging.syslog.backend = "syslog-ng";

      providers.services.units.syslogd = {
        description = "system logging daemon";

        type.service = {
          command = lib.concatStringsSep " " [
            (lib.getExe' cfg.package "syslog-ng")
            "--foreground"
            "--cfgfile=${configFile}"
            "--persist-file=${stateDir}/syslog-ng.persist"
            "--control=/run/syslog-ng.ctl"
            "--pidfile=/run/syslog-ng.pid"
          ];

          # ready once it listens on /dev/log, not merely once running. A datagram socket, so
          # the path, not a connect.
          readiness.waitFor.path.path = "/dev/log";
        };

        # The unit is `syslogd`, as for the other syslog daemons, so enabling two conflicts.
        # The device manager first, for /dev/log.
        requires = [
          # /var/log is created by the base tmpfiles rules
          "tmpfiles-setup"
        ]
        ++ config.providers.devices.lib.upTo "coldplugged";
      };

      providers.services.tmpfiles.rules = [
        {
          path = stateDir;
          type.directory.mode = "0700";
        }
      ];
    }
  );
}
