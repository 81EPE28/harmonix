# how services.elogind runs, as providers.services units
{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.services.elogind;
in
{
  config = lib.mkIf cfg.enable {
    providers.services.units.elogind = {
      description = "login manager";

      # the bus, which is how it is reached, the logger, and /run, where it keeps sessions.
      # Anything which wants a session tracked names this unit - a login prompt, polkit.
      requires = [
        "tmpfiles-setup"
      ]
      ++ config.providers.services.lib.present [
        "dbus"
        "syslogd"
      ];

      # read from fixed paths, so named here to restart the daemon on change
      type.service.reloadTriggers = [
        cfg.loginConf
        cfg.sleepConf
      ];

      type.service = {
        command = "${cfg.package}/libexec/elogind";

        # sd_notify where observable, otherwise ready once spawned
        readiness = [
          "notify"
          "fork"
        ];
      };

      environment = {
        SYSTEMD_LOG_TARGET = "syslog";
      }
      // lib.optionalAttrs cfg.debug {
        SYSTEMD_LOG_LEVEL = "debug";
      };
    };
  };
}
