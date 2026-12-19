# A LUKS device opened in the initrd, with its passphrase typed on the console.
{
  pkgs,
  lib,
  backend,
  ...
}:
let
  passphrase = "hunter2";

  # ext4, then encrypted in place: no root or device-mapper needed to build it
  image =
    pkgs.runCommand "luks.img"
      {
        nativeBuildInputs = [
          pkgs.cryptsetup
          pkgs.e2fsprogs
        ];
      }
      ''
        truncate -s 64M $out
        # the header takes 16M of the image, so the filesystem must leave room for it
        mkfs.ext4 -q $out 48M
        echo -n ${passphrase} | cryptsetup reencrypt --encrypt --type luks2 --pbkdf pbkdf2 \
          --reduce-device-size 16M --batch-mode --disable-locks --key-file - $out
      '';
in
{
  name = "initrd.luks-${backend}";

  nodes.machine = {
    imports = [ (import ../modules-vm/base.nix { inherit backend; }) ];
    boot.initrd.enable = true;
    virtualisation.qemu.rootImage = image;

    fileSystems."secret" = {
      device = "/dev/vda";
      fsType = "luks";
      neededForBoot = true;
    };

    fileSystems."/secret" = {
      device = "/dev/mapper/secret";
      fsType = "ext4";
      neededForBoot = true;
    };
  };

  testScript = ''
    machine.start()

    with subtest("the passphrase is asked for on the console"):
        machine.wait_for_console_text("Enter passphrase", timeout=180)
        machine.send_console("${passphrase}\n")

    with subtest("the opened device is mounted"):
        machine.succeed("mountpoint -q /secret")
        machine.succeed("test -e /secret/lost+found")

    machine.shutdown()
  '';
}
