{ lib, ... }:
{
  imports = [
    ./providers.services.nix
    ./bootspec.nix
    ./efi.nix
    ./initrd.nix
    ./initrd-mount.nix
    ./kernel.nix
    ./root.nix
    ./sysctl.nix
  ];

  options.boot.init = lib.mkOption {
    type = lib.types.path;
    description = ''
      Executable run as stage-2 PID 1, symlinked as `''${config.system.build.toplevel}/init`.
      Set by the backend selected in {option}`providers.services.backend`.
    '';
  };
}
