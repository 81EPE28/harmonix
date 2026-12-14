# services.wpa_supplicant as providers.services units.
{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.services.wpa_supplicant;

  # one `-i ... -N` group per interface; nl80211, with wext as fallback
  interfaceArgs = lib.concatMapStringsSep " -N " (
    i: "-i ${i} -c ${cfg.configFile} -D nl80211,wext"
  ) cfg.interfaces;

  command = lib.concatStringsSep " " (
    [ (lib.getExe' cfg.package "wpa_supplicant") ]
    ++ lib.optional cfg.dbus "-u"
    ++ lib.optional cfg.debug "-dd"
    ++ lib.optional (cfg.interfaces != [ ]) interfaceArgs
  );
in
{
  config = lib.mkIf cfg.enable {
    providers.services.units.wpa_supplicant = {
      description = "wireless supplicant";

      # the bus it is on, the logger, and the firewall where there is one
      requires = [
        "tmpfiles-setup"
      ]
      ++ config.providers.services.lib.present [
        "dbus"
        "syslogd"
        "nftables"
      ];

      # for the reload; the command already names the config
      type.service.reloadTriggers = lib.optional (cfg.interfaces != [ ]) cfg.configFile;

      type.service = {
        inherit command;

        # rereads the config of interfaces it manages; ones added over D-Bus are untouched
        reload = "${lib.getExe' pkgs.procps "pkill"} -HUP -x wpa_supplicant";

        # up once it owns its bus name, so a network manager can use it. Bounded.
        readiness = lib.mkIf cfg.dbus {
          waitFor.check.command = pkgs.writeShellScript "wpa_supplicant-ready" ''
            for _ in $(${lib.getExe' pkgs.coreutils "seq"} 100); do
              if ${lib.getExe' pkgs.dbus "dbus-send"} --system --print-reply \
                  --dest=org.freedesktop.DBus /org/freedesktop/DBus \
                  org.freedesktop.DBus.NameHasOwner string:fi.w1.wpa_supplicant1 2>/dev/null \
                  | ${lib.getExe' pkgs.gnugrep "grep"} -q 'boolean true'; then
                exit 0
              fi
              ${lib.getExe' pkgs.coreutils "sleep"} 0.1
            done

            echo "wpa_supplicant: fi.w1.wpa_supplicant1 not on the bus after 10s" >&2
            exit 1
          '';
        };
      };
    };
  };
}
