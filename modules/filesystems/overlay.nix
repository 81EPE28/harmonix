# overlayfs. Built as a kernel module, so the initrd must load it. Enabled by
# modules/boot/initrd.nix when a neededForBoot filesystem is an overlay.
{ config, lib, ... }:
{
  options = {
    boot.initrd.supportedFilesystems.overlay = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Whether to enable support for the `overlay` filesystem in the initial ramdisk.
        '';
      };
    };

    boot.supportedFilesystems.overlay = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Whether to enable support for the `overlay` filesystem.
        '';
      };
    };
  };

  config = {
    boot.initrd.kernelModules = lib.mkIf config.boot.initrd.supportedFilesystems.overlay.enable [
      "overlay"
    ];

    boot.kernelModules = lib.mkIf config.boot.supportedFilesystems.overlay.enable [ "overlay" ];
  };
}
