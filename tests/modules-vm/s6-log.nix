# each unit logs to its own directory, through s6-log running as the log account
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
  name = "modules.s6-log-${backend}";

  nodes.machine =
    { config, ... }:
    {
      imports = [ (import ./base.nix { inherit backend; }) ];

      services.s6-log.enable = true;

      providers.services.units = {
        greeter = {
          requires = [ "tmpfiles-setup" ];
          type.service.command = pkgs.writeShellScript "greeter" ''
            echo greeter-says-hello
            exec ${lib.getExe' pkgs.coreutils "sleep"} infinity
          '';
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

    with subtest("a unit's output lands in its own directory"):
        machine.wait_until_succeeds(
            "grep -q greeter-says-hello /var/log/greeter/current", timeout=60
        )

    with subtest("written by the log account, not root"):
        machine.succeed("test \"$(stat -c %U /var/log/greeter)\" = log")
        machine.succeed("test \"$(stat -c %U /var/log/greeter/current)\" = log")
        # the greeter's logger only: s6-linux-init has a catch-all s6-log of its own, as root
        machine.succeed("pgrep -u log -f 's6-log .*/var/log/greeter'")
        machine.fail("pgrep -u root -f 's6-log .*/var/log/greeter'")

    machine.shutdown()
  '';
}
