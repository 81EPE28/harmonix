# syslog through s6-socklog, written down by s6-log: what a program sends to /dev/log lands in
# /var/log/syslogd, and neither daemon runs as root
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
  name = "modules.s6-socklog-${backend}";

  nodes.machine =
    { config, ... }:
    {
      imports = [ (import ./base.nix { inherit backend; }) ];

      services.s6-socklog.enable = true;
      services.s6-log.enable = true;

      providers.services.units.booted = coreLib.bootedUnit config.providers.services.units;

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

    with subtest("a message sent to /dev/log lands in syslogd's log"):
        machine.succeed("${lib.getExe' pkgs.util-linux "logger"} -t probe hello-from-logger")
        machine.wait_until_succeeds(
            "grep -q 'probe.*hello-from-logger' /var/log/syslogd/current", timeout=60
        )

    with subtest("s6-socklog runs as the log account"):
        machine.succeed("pgrep -u log -x s6-socklog")
        machine.fail("pgrep -u root -x s6-socklog")

    machine.shutdown()
  '';
}
