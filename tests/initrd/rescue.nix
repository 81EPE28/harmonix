# A filesystem the initrd cannot mount stops the boot at the rescue shell. Leaving it carries
# on with what is mounted.
{
  lib,
  backend,
  ...
}:
{
  name = "initrd.rescue-${backend}";

  nodes.machine = {
    imports = [ (import ../modules-vm/base.nix { inherit backend; }) ];
    boot.initrd.enable = true;
    boot.initrd.emergencyAccess = true;

    # no such disk
    fileSystems."/missing" = {
      device = "/dev/vdz";
      fsType = "ext4";
      neededForBoot = true;
    };
  };

  testScript =
    { nodes }:
    let
      initrd = nodes.machine.config.providers.services.initrd;
      hosted = nodes.machine.config.providers.init.initrd.backend == "finix-initrd";
    in
    ''
      machine.start()

      with subtest("the failed wait opens the rescue shell"):
          machine.wait_for_console_text("/dev/vdz did not appear after 90s", timeout=180)
          machine.wait_for_console_text("to continue:")

      with subtest("leaving it boots the system, without the missing filesystem"):
          ${
            if hosted then
              ''
                machine.send_console("exit\n")
              ''
            else
              ''
                # finit's rescue shell does not switch by itself
                machine.wait_for_console_text("#", timeout=60)
                machine.send_console("${initrd.switchCommand}\n")
              ''
          }
          machine.succeed("true")
          machine.fail("mountpoint -q /missing")

      machine.shutdown()
    '';
}
