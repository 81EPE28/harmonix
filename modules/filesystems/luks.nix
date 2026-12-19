{
  config,
  pkgs,
  lib,
  utils,
  ...
}:
{
  options = {
    boot.initrd.supportedFilesystems.luks = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Whether to enable LUKS encrypted device support in the initial ramdisk.
        '';
      };

      packages = lib.mkOption {
        type = with lib.types; listOf package;
        default = [ pkgs.cryptsetup ];
        description = ''
          Packages providing LUKS utilities in the initial ramdisk.
        '';
      };
    };

    boot.supportedFilesystems.luks = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Whether to enable LUKS encrypted device support.
        '';
      };

      packages = lib.mkOption {
        type = with lib.types; listOf package;
        default = [ pkgs.cryptsetup ];
        description = ''
          Packages providing LUKS utilities.
        '';
      };
    };
  };

  config = lib.mkMerge [
    (lib.mkIf config.boot.initrd.supportedFilesystems.luks.enable {
      boot.initrd.availableKernelModules = [
        "dm_mod"
        "dm_crypt"
        "aes"
        "blowfish"
        "twofish"
        "serpent"
        "cbc"
        "xts"
        "lrw"
        "ecb"
        "sha1"
        "sha256"
        "sha512"
        "af_alg"
        "algif_skcipher"
        "cryptd"
        "input_leds"
      ]
      ++ lib.optionals (lib.versionOlder config.boot.kernelPackages.kernel.version "7.0") [
        "aes_generic"
      ];

      providers.services.initrd.units.luks =
        let
          devices = lib.filterAttrs (_: fs: fs.fsType == "luks") config.fileSystems;
        in
        {
          enable = devices != { };
          description = "open LUKS devices";
          requires = map (dev: "wait-dev-${utils.escapePath dev.device}") (lib.attrValues devices);

          # the passphrase prompt is on the console
          type.oneshot.command = toString (
            pkgs.writeScript "luks-open" ''
              #!/bin/sh
              exec </dev/console >/dev/console 2>&1
              ${lib.concatMapAttrsStringSep "\n" (
                name: dev:
                # `defaults` is the mount option default, not a cryptsetup flag. setsid -c makes the
                # console the controlling terminal, which the passphrase prompt reads.
                "DM_DISABLE_UDEV=1 ${pkgs.util-linux}/bin/setsid -c -w cryptsetup open ${lib.concatStringsSep " " (lib.remove "defaults" dev.options)} ${dev.device} ${name}"
              ) devices}
            ''
          );
        };
    })
  ];
}
