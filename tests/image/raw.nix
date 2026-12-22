{
  name = "image-raw";

  nodes =
    let
      rawNode =
        bootMode:
        { config, ... }:
        let
          image = config.system.build.images.raw;
        in
        {
          # build the same image the `raw` variant produces
          imports = [ ../../modules/image/raw.nix ];

          providers.services.backend = "finit";
          services.getty.enable = true;
          services.mdevd.enable = true;

          virtualisation.qemu.bootMode = bootMode;
          virtualisation.qemu.diskImage = "${image}/${image.passthru.filePath}";
          virtualisation.qemu.growDiskImage = true;
          virtualisation.qemu.extraArgs = [
            "-drive"
            "file=disk.img,format=raw"
          ];
        };
    in
    {
      uefi = rawNode "uefi";
      bios = rawNode "bios";
    };

  testScript = ''
    with subtest("uefi"):
      uefi.start()

      uefi.wait_for_console_text("harmonix - stage 1")
      uefi.wait_for_console_text("harmonix - stage 2")
      uefi.wait_for_console_text("entering runlevel S")
      uefi.wait_for_console_text("entering runlevel 2")
      uefi.wait_for_console_text("Starting tty-tty1")

      uefi.succeed("/run/current-system/bin/switch-to-configuration boot")
      uefi.succeed("test $(df -k / | tail -1 | tr -s ' ' | cut -d' ' -f2) -gt 1000000")
      print("raw image booted to runlevel 2 successfully")

      uefi.shutdown()

    with subtest("bios"):
      bios.start()

      bios.wait_for_console_text("harmonix - stage 1")
      bios.wait_for_console_text("harmonix - stage 2")
      bios.wait_for_console_text("entering runlevel S")
      bios.wait_for_console_text("entering runlevel 2")
      bios.wait_for_console_text("Starting tty-tty1")

      bios.succeed("/run/current-system/bin/switch-to-configuration boot")
      bios.succeed("test $(df -k / | tail -1 | tr -s ' ' | cut -d' ' -f2) -gt 1000000")
      print("raw image booted to runlevel 2 successfully")

      bios.shutdown()
  '';
}
