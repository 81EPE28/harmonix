# syslog through syslog-ng: what a program sends to /dev/log lands in /var/log/messages, and
# extraConfig adds to the default configuration rather than replacing it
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
  name = "modules.syslog-ng-${backend}";

  nodes.machine =
    { config, ... }:
    {
      imports = [ (import ./base.nix { inherit backend; }) ];

      services.syslog-ng.enable = true;
      services.syslog-ng.extraConfig = ''
        destination d_probe { file("/var/log/probe"); };
        log { source(s_local); filter { program("probe"); }; destination(d_probe); };
      '';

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

    with subtest("a message sent to /dev/log lands in /var/log/messages"):
        machine.succeed("${lib.getExe' pkgs.util-linux "logger"} -t probe hello-from-logger")
        machine.wait_until_succeeds(
            "grep -q 'probe.*hello-from-logger' /var/log/messages", timeout=60
        )

    with subtest("and in the file extraConfig adds"):
        machine.wait_until_succeeds(
            "grep -q 'probe.*hello-from-logger' /var/log/probe", timeout=60
        )

    machine.shutdown()
  '';
}
