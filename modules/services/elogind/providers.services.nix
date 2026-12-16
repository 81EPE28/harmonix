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

        # Ready once it owns org.freedesktop.login1: sd_notify where observable, otherwise ask
        # the bus. Not `fork`: a login started before then gets no session from pam_elogind,
        # which is optional and so fails silently, and no XDG_RUNTIME_DIR.
        readiness = [
          "notify"
          {
            waitFor.check.command = pkgs.writeShellScript "elogind-ready" ''
              for _ in $(${lib.getExe' pkgs.coreutils "seq"} 300); do
                ${lib.getExe' pkgs.dbus "dbus-send"} --system --print-reply \
                  --dest=org.freedesktop.DBus /org/freedesktop/DBus \
                  org.freedesktop.DBus.GetNameOwner string:org.freedesktop.login1 \
                  >/dev/null 2>&1 && exit 0
                ${lib.getExe' pkgs.coreutils "sleep"} 0.1
              done
              exit 1
            '';
          }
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
