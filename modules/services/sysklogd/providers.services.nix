# services.sysklogd as providers.services units.
{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.services.sysklogd;
in
{
  config = lib.mkIf cfg.enable {
    providers.services.units.syslogd = {
      description = "system logging daemon";

      type.service = {
        command = "${cfg.package}/bin/syslogd -F";

        # `-F` runs in the foreground, so ready means running. Not pidfile, which dinit reads as
        # a forking daemon and would time out on.
        readiness = "fork";
      };

      # The unit is `syslogd`, as for rsyslog; units that log name it through `present`. After
      # the device manager's coldplug, not settle: /dev/log only needs the manager started.
      requires = [
        # /var/log is created by the base tmpfiles rules
        "tmpfiles-setup"
      ]
      ++ config.providers.devices.lib.upTo "coldplugged"

      # and whatever mounts a preserved /var/log, or the logger writes beneath the mount.
      # Through `present`, since the preservation module is not finix's.
      ++ config.providers.services.lib.present [ "preservation" ];
    };
  };
}
