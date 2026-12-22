# services.sessiond-backlight as providers.services units.
{
  config,
  lib,
  ...
}:
let
  cfg = config.services.sessiond-backlight;
in
{
  config = lib.mkIf cfg.enable {
    providers.services.units.sessiond-backlight = {
      description = "set brightness for active local sessions";

      # sessiond, which it asks about callers
      requires = [ "sessiond" ] ++ config.providers.services.lib.present [ "syslogd" ];

      type.service.command = "${lib.getExe cfg.package} --log-target syslog";
      environment.LOG_LEVEL = if cfg.debug then "debug" else lib.mkDefault "info";
    };
  };
}
