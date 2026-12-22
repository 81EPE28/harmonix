# The initrd's units mount the system and hand over to it.
{
  lib,
  backend,
  ...
}:
{
  name = "initrd.basic-${backend}";

  nodes.machine = {
    imports = [ (import ../modules-vm/base.nix { inherit backend; }) ];
    boot.initrd.enable = true;
  };

  testScript =
    { nodes }:
    let
      hosted = nodes.machine.config.providers.init.initrd.backend == "harmonix-initrd";
    in
    ''
      hosted = ${if hosted then "True" else "False"}

      machine.start()
      if hosted:
          machine.wait_for_console_text("harmonix-initrd: switching to the real system")
      machine.succeed("true")

      if hosted:
          with subtest("harmonix-rc ran the initrd's units, and their state moved along with /run"):
              # what `switch-root` requires, so ready before the switch; mdevd's coldplug may not be
              for unit in ["kernel-modules", "mount-root"]:
                  machine.succeed(f"test -e /run/initrd-services/{unit}.ready")
      else:
          with subtest("finit ran the initrd: harmonix-rc did not"):
              machine.succeed("test ! -e /run/initrd-services")

      machine.shutdown()
    '';
}
