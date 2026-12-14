# services.sessiond as providers.services units.
{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.services.sessiond;
in
{
  config = lib.mkIf cfg.enable {
    providers.services.units.sessiond = {
      description = "Session management daemon";

      # the bus it is reached over, the logger, and /run
      requires = [
        "tmpfiles-setup"
      ]
      ++ config.providers.services.lib.present [
        "dbus"
        "syslogd"
      ];

      type.service = {
        command = "${lib.getExe' cfg.package "sessiond"} --config ${cfg.configFile} --log-target syslog";

        # sd_notify where the backend supports it, otherwise ready once spawned
        readiness =
          if lib.elem "notify" config.providers.services.supportedFeatures.readiness then
            "notify"
          else
            "fork";
      };

      environment =
        if cfg.debug then
          {
            LOG_LEVEL = "debug";
          }
        else
          {
            LOG_LEVEL = lib.mkDefault "info";
          };
    };
  };
}
