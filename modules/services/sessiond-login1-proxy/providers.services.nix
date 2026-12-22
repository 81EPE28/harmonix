# services.sessiond-login1-proxy as providers.services units.
{
  config,
  lib,
  ...
}:
let
  cfg = config.services.sessiond-login1-proxy;
in
{
  config = lib.mkIf cfg.enable {
    providers.services.units.sessiond-login1-proxy = {
      description = "login1-compatible service for sessiond";

      # sessiond, whose sessions it checks callers against; it finds sessiond-backlight and
      # sessiond-power by itself, retrying every few seconds
      requires = [
        "sessiond"
        "dbus"
      ]
      ++ config.providers.services.lib.present [ "syslogd" ];

      type.service.command = "${lib.getExe cfg.package} --log-target syslog";
      environment.LOG_LEVEL = if cfg.debug then "debug" else lib.mkDefault "info";
    };
  };
}
