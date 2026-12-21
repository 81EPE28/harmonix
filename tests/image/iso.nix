{
  name = "image-iso";

  nodes =
    let
      isoNode =
        bootMode:
        { config, lib, ... }:
        let
          image = config.system.build.images.iso;
        in
        {
          # build the same image the `iso` variant produces
          imports = [ ../../modules/image/iso.nix ];

          providers.services.backend = "finit";
          services.getty.enable = true;
          services.mdevd.enable = true;
          services.nix-daemon.enable = true;

          virtualisation.qemu.bootMode = bootMode;
          virtualisation.qemu.extraArgs = [
            "-drive"
            "file=${image}/${image.passthru.filePath},media=cdrom,readonly=on"
          ]
          ++ lib.optionals (bootMode == "bios") [
            "-boot"
            "order=d"
          ];
        };
    in
    {
      uefi = isoNode "uefi";
      bios = isoNode "bios";
    };

  testScript = ''
    with subtest("uefi"):
      uefi.start()

      uefi.wait_for_console_text("harmonix - stage 1")
      uefi.wait_for_console_text("harmonix - stage 2")
      uefi.wait_for_console_text("entering runlevel S")
      uefi.wait_for_console_text("entering runlevel 2")
      uefi.wait_for_console_text("Starting tty-tty1")

      uefi.succeed("touch /nix/store/.rw-check")
      # registration is a unit like any other, and can still be running once getty is up
      uefi.wait_until_succeeds("test -n \"$(nix-store -q --references $(readlink -f /run/current-system))\"", timeout=300)
      print("iso image booted to runlevel 2 successfully")

      uefi.shutdown()

    with subtest("bios"):
      bios.start()

      bios.wait_for_console_text("harmonix - stage 1")
      bios.wait_for_console_text("harmonix - stage 2")
      bios.wait_for_console_text("entering runlevel S")
      bios.wait_for_console_text("entering runlevel 2")
      bios.wait_for_console_text("Starting tty-tty1")

      bios.succeed("touch /nix/store/.rw-check")
      bios.wait_until_succeeds("test -n \"$(nix-store -q --references $(readlink -f /run/current-system))\"", timeout=300)
      print("iso image booted to runlevel 2 successfully")

      bios.shutdown()
  '';
}
