# units log to syslog through finit's logit, tagged with their names
{
  pkgs,
  lib,
  backend,
  ...
}:
let
  coreLib = import ../providers/core/lib.nix { inherit pkgs lib; };
in
{
  name = "modules.logit-${backend}";

  nodes.machine =
    { config, ... }:
    {
      imports = [ (import ./base.nix { inherit backend; }) ];

      services.sysklogd.enable = true;
      services.sysklogd.extraConfig = "*.* /var/log/units";
      services.logit.enable = true;

      providers.services.units = {
        talker = {
          type.service.command = pkgs.writeShellScript "talker" ''
            echo talker-says-hello
            exec ${lib.getExe' pkgs.coreutils "sleep"} infinity
          '';
          requires = [ "syslogd" ];
        };

        booted = coreLib.bootedUnit config.providers.services.units;
      };

      providers.services.tmpfiles.rules = [
        {
          path = coreLib.markerDir;
          type.directory.mode = "1777";
        }
      ];
    };

  testScript = ''
    machine.start()
    machine.wait_until_succeeds("test -e ${coreLib.bootedMarker}", timeout=300)

    with subtest("a unit's output reaches syslog, tagged with its name"):
        machine.wait_until_succeeds(
            "grep -q 'talker.*talker-says-hello' /var/log/units", timeout=60
        )

    machine.shutdown()
  '';
}
