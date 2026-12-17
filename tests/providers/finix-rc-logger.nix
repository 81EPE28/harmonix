# finix-rc starts a unit's logger only once the unit's requires are met.
#
# A required unit can be what puts the logger's directory in place: preservation mounts /var/log
# on a machine without an initrd. Here a oneshot mounts a fresh tmpfs over /var/log, and a
# service behind it must log into the mount, not into the directory it hides.
{
  name = "providers.finix-rc-logger";

  nodes.machine =
    { pkgs, lib, ... }:
    {
      imports = [
        (import ./core/base.nix {
          backend = "sinit";
          coreLib = import ./core/lib.nix { inherit pkgs lib; };
        })
      ];

      # each unit's output to /var/log/<unit>/current
      providers.services.log.command = [
        "${pkgs.writeShellScript "s6-log-unit" ''
          ${lib.getExe' pkgs.coreutils "mkdir"} -p /var/log
          exec ${pkgs.s6}/bin/s6-log /var/log/"$1"
        ''}"
        "%n"
      ];

      providers.services.units = {
        mount-log = {
          requires = [ "tmpfiles-setup" ];
          type.oneshot.command = "${lib.getExe' pkgs.util-linux "mount"} -t tmpfs tmpfs /var/log";
        };

        behind-mount = {
          requires = [ "mount-log" ];
          type.service.command = pkgs.writeShellScript "behind-mount" ''
            echo behind-mount-says-hello
            exec ${lib.getExe' pkgs.coreutils "sleep"} infinity
          '';
        };
      };
    };

  testScript = ''
    machine.start()
    machine.wait_until_succeeds("test -e /run/core-test/booted", timeout=240)

    with subtest("the logger writes into the mount its unit required"):
        machine.wait_until_succeeds("grep -q behind-mount-says-hello /var/log/behind-mount/current", timeout=60)

    machine.shutdown()
  '';
}
