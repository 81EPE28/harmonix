{
  config,
  pkgs,
  lib,
  utils,
  ...
}:
{
  options = {
    boot.initrd.supportedFilesystems.lvm = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Whether to enable LVM support in the initial ramdisk.
        '';
      };

      packages = lib.mkOption {
        type = with lib.types; listOf package;
        default = [ pkgs.lvm2 ];
        description = ''
          Packages providing LVM utilities in the initial ramdisk.
        '';
      };
    };

    boot.supportedFilesystems.lvm = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Whether to enable LVM support.
        '';
      };

      packages = lib.mkOption {
        type = with lib.types; listOf package;
        default = [ pkgs.lvm2 ];
        description = ''
          Packages providing lvm utilities.
        '';
      };
    };
  };

  config = lib.mkMerge [
    (lib.mkIf config.boot.supportedFilesystems.lvm.enable {
      boot.kernelModules = [ "dm_mod" ];
    })

    (lib.mkIf config.boot.initrd.supportedFilesystems.lvm.enable {
      boot.initrd.kernelModules = [ "dm_mod" ];

      providers.services.initrd.units.lvm = {
        description = "activate LVM volume groups";
        requires = [
          "kernel-modules"
        ]
        ++ map (fs: "wait-dev-${utils.escapePath fs.device}") (
          lib.filter (fs: fs.fsType == "lvm") (lib.attrValues config.fileSystems)
        );

        type.oneshot.command = toString (
          pkgs.writeScript "lvm-activate" ''
            #!/bin/sh
            lvm vgchange -ay --noudevsync
            dmsetup mknodes
            lvm vgmknodes
          ''
        );
      };
    })
  ];
}
