{
  name = "image-qcow2";

  nodes.machine =
    { config, ... }:
    let
      image = config.system.build.images.qcow2;
    in
    {
      # build the same image the `qcow2` variant produces
      imports = [ ../../modules/image/qcow2.nix ];

      providers.services.backend = "finit";
      services.getty.enable = true;
      services.mdevd.enable = true;

      virtualisation.qemu.bootMode = "uefi";
      virtualisation.qemu.diskImage = "${image}/${image.passthru.filePath}";
      virtualisation.qemu.extraArgs = [
        "-drive"
        "file=disk.img,format=qcow2"
      ];
    };

  testScript = ''
    machine.start()

    machine.wait_for_console_text("harmonix - stage 1")
    machine.wait_for_console_text("harmonix - stage 2")
    machine.wait_for_console_text("entering runlevel S")
    machine.wait_for_console_text("entering runlevel 2")
    machine.wait_for_console_text("Starting tty-tty1")

    print("qcow2 image booted to runlevel 2 successfully")

    machine.shutdown()
  '';
}
