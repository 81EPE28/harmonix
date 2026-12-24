# each unit logs to its own directory, through daemontools' multilog running as the log account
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
  name = "modules.multilog-${backend}";

  nodes.machine =
    { config, ... }:
    {
      imports = [ (import ./base.nix { inherit backend; }) ];

      services.multilog.enable = true;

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
        machine.succeed("pgrep -u log -f 'multilog .*/var/log/greeter'")
        machine.fail("pgrep -u root -f 'multilog .*/var/log/greeter'")

    machine.shutdown()
  '';
}
