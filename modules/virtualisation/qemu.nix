{
  config,
  pkgs,
  lib,
  ...
}:

let
  cfg = config.virtualisation.qemu;
  useBootLoader = cfg.bootMode != "kernel";

  qemuCommand =
    qemuPkg:
    let
      hostStdenv = qemuPkg.stdenv;
      hostSystem = hostStdenv.system;
      guestSystem = pkgs.stdenv.hostPlatform.system;

      linuxHostGuestMatrix = {
        x86_64-linux = [
          "${qemuPkg}/bin/qemu-system-x86_64"
          "-machine"
          (if useBootLoader then "q35,accel=kvm:tcg" else "accel=kvm:tcg")
          "-cpu"
          "max"
        ];
        armv7l-linux = [
          "${qemuPkg}/bin/qemu-system-arm"
          "-machine"
          "virt,accel=kvm:tcg"
          "-cpu"
          "max"
        ];
        aarch64-linux = [
          "${qemuPkg}/bin/qemu-system-aarch64"
          "-machine"
          "virt,gic-version=max,accel=kvm:tcg"
          "-cpu"
          "max"
        ];
        powerpc64le-linux = [
          "${qemuPkg}/bin/qemu-system-ppc64"
          "-machine"
          "powernv"
        ];
        powerpc64-linux = [
          "${qemuPkg}/bin/qemu-system-ppc64"
          "-machine"
          "powernv"
        ];
        riscv32-linux = [
          "${qemuPkg}/bin/qemu-system-riscv32"
          "-machine"
          "virt"
        ];
        riscv64-linux = [
          "${qemuPkg}/bin/qemu-system-riscv64"
          "-machine"
          "virt"
        ];
        x86_64-darwin = [
          "${qemuPkg}/bin/qemu-system-x86_64"
          "-machine"
          "accel=kvm:tcg"
          "-cpu"
          "max"
        ];
      };
      otherHostGuestMatrix = {
        aarch64-darwin = {
          aarch64-linux = [
            "${qemuPkg}/bin/qemu-system-aarch64"
            "-machine"
            "virt,gic-version=2,accel=hvf:tcg"
            "-cpu"
            "max"
          ];
          inherit (otherHostGuestMatrix.x86_64-darwin) x86_64-linux;
        };
        x86_64-darwin = {
          x86_64-linux = [
            "${qemuPkg}/bin/qemu-system-x86_64"
            "-machine"
            "type=q35,accel=hvf:tcg"
            "-cpu"
            "max"
          ];
        };
      };

      throwUnsupportedHostSystem =
        let
          supportedSystems = [ "linux" ] ++ (lib.attrNames otherHostGuestMatrix);
        in
        throw "Unsupported host system ${hostSystem}, supported: ${lib.concatStringsSep ", " supportedSystems}";
      throwUnsupportedGuestSystem =
        guestMap:
        throw "Unsupported guest system ${guestSystem} for host ${hostSystem}, supported: ${lib.concatStringsSep ", " (lib.attrNames guestMap)}";
    in
    if hostStdenv.hostPlatform.isLinux then
      linuxHostGuestMatrix.${guestSystem} or "${qemuPkg}/bin/qemu-kvm"
    else
      let
        guestMap = otherHostGuestMatrix.${hostSystem} or throwUnsupportedHostSystem;
      in
      guestMap.${guestSystem} or (throwUnsupportedGuestSystem guestMap);

  bootModeArgs = {
    bios = [ ];
    kernel = [
      "-kernel"
      "${config.boot.kernelPackages.kernel}/${
        config.boot.kernelPackages.kernel.target
          or config.boot.kernelPackages.stdenv.hostPlatform.linux-kernel.target
      }"
    ]
    # without an initrd, only the kernel; root parameters come from modules/boot/root.nix
    ++ lib.optionals config.boot.initrd.enable [
      "-initrd"
      "${config.boot.initrd.package}/initrd"
    ]
    ++ lib.optionals (cfg.rootImage != null) [
      "-drive"
      # snapshot=on: the image is in the store, so writes go to a temporary overlay and the
      # machine still gets a writable root
      "file=${cfg.rootImage},format=raw,if=virtio,snapshot=on"
    ]
    ++ [
      "-append"
      (toString (
        config.boot.kernelParams
        ++ cfg.kernelParams
        ++ [
          # the same spelling the bootspec writes: relative to the filesystem the kernel mounts
          "init=${config.boot.kernelStorePath}${lib.removePrefix builtins.storeDir "${config.system.topLevel}"}/init"
        ]
      ))
    ];
    uefi = [
      "-drive"
      "if=pflash,format=raw,unit=0,readonly=on,file=${pkgs.OVMF.firmware}"
      # the writable VARS copy is created by the VM start script in its working directory
      "-drive"
      "if=pflash,format=raw,unit=1,readonly=off,file=${config.networking.hostName}-efi-vars.fd"
    ];
  };
in
{
  imports = [ ./common.nix ];

  options = {
    virtualisation.qemu = {
      package = lib.mkPackageOption pkgs [ "qemu" ] { };

      bootMode = lib.mkOption {
        type = lib.types.enum [
          "kernel"
          "bios"
          "uefi"
        ];
        default = "kernel";
        description = ''
          Boot method used to load the guest.
        '';
      };

      serialDevice = lib.mkOption {
        type = lib.types.str;
        readOnly = true;
        default =
          if pkgs.stdenv.hostPlatform.isx86 then
            "ttyS0"
          else if pkgs.stdenv.hostPlatform.isAarch then
            "ttyAMA0"
          else
            throw "unknown QEMU serial device for ${pkgs.stdenv.hostPlatform.system}";
        description = ''
          Name of the guest tty backed by the QEMU serial port.
        '';
      };

      argv = lib.mkOption {
        type = with lib.types; listOf str;
        readOnly = true;
        description = ''
          Command-line for starting the host QEMU.
        '';
      };

      extraArgs = lib.mkOption {
        type = with lib.types; listOf str;
        description = ''
          Extra command-line options for starting the host QEMU.
        '';
      };

      sharedDirectories = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule {
            options.source = lib.mkOption {
              type = lib.types.str;
              description = "The path of the directory to share, can be a shell variable";
            };
            options.target = lib.mkOption {
              type = lib.types.path;
              description = "The mount point of the directory inside the virtual machine";
            };
            options.securityModel = lib.mkOption {
              type = lib.types.enum [
                "passthrough"
                "mapped-xattr"
                "mapped-file"
                "none"
              ];
              default = "mapped-xattr";
              description = ''
                The security model to use for this share:

                - `passthrough`: files are stored using the same credentials as they are created on the guest (this requires QEMU to run as root)
                - `mapped-xattr`: some of the file attributes like uid, gid, mode bits and link target are stored as file attributes
                - `mapped-file`: the attributes are stored in the hidden .virtfs_metadata directory. Directories exported by this security model cannot interact with other unix tools
                - `none`: same as "passthrough" except the sever won't report failures if it fails to set file attributes like ownership
              '';
            };
          }
        );
        default = { };
        example = {
          my-share = {
            source = "/path/to/be/shared";
            target = "/mnt/shared";
          };
        };
        description = ''
          An attributes set of directories that will be shared with the
          virtual machine using VirtFS (9P filesystem over VirtIO).
          The attribute name will be used as the 9P mount tag.
        '';
      };

      nics = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule {
            options = {
              args = lib.mkOption {
                type = with lib.types; listOf str;
                default = [ ];
                example = [ "model=virtio-net-pci" ];
              };
            };
          }
        );
        default = { };
        description = ''
          Network interface cards to add to the VM.
        '';
      };

      rootImage = lib.mkOption {
        type = with lib.types; nullOr path;
        default = null;
        description = ''
          A raw disk image to attach as the first virtio disk, which the guest sees as
          `/dev/vda`.

          For booting without an initrd, where the kernel needs a disk to mount as the root.
          Writes go to a temporary overlay.
        '';
      };

      kernelParams = lib.mkOption {
        type = with lib.types; listOf str;
        default = [ ];
        description = ''
          Extra kernel parameters, appended to the ones the machine itself asks for.

          Kept out of `boot.kernelParams`, so they can name store paths derived from the system
          closure.
        '';
      };

      mountHostNixStore = lib.mkOption {
        type = lib.types.bool;
        default = !useBootLoader && config.boot.initrd.enable;
        defaultText = lib.literalExpression ''config.virtualisation.qemu.bootMode == "kernel" && config.boot.initrd.enable'';
        description = ''
          Mount the host Nix store as a 9p mount.
        '';
      };

    };
  };

  config = {

    # limine needs more low memory to load the kernel than the kernel boot path does.
    virtualisation.memorySize = lib.mkIf (cfg.bootMode == "uefi") (lib.mkDefault 2048);

    assertions = [
      {
        assertion = cfg.bootMode != "uefi" || config.virtualisation.memorySize >= 2048;
        message = "UEFI boot via limine needs at least 2048 MiB of guest memory.";
      }
    ];

    boot.kernelParams = [ "console=${cfg.serialDevice},115200n8" ];

    boot.initrd.kernelModules = [
      "virtio_pci" # TODO: platforms without PCI.
      "virtio_blk"
      "virtio_console"
      "virtio_net"
    ]
    ++ lib.optional (cfg.sharedDirectories != { }) "9pnet_virtio";

    # through `virtualisation.fileSystems`, so vm-variant.nix can replace the machine's disks
    # without dropping the store mount
    virtualisation.fileSystems = lib.mkMerge (
      [
        (lib.mapAttrs' (tag: share: {
          name = share.target;
          value.device = tag;
          value.fsType = "9p";
          value.neededForBoot = true;
          value.options = [
            "trans=virtio"
            "version=9p2000.L"
          ]
          ++ lib.optional (tag == "nix-store") "cache=loose";
        }) cfg.sharedDirectories)
      ]
      ++ lib.optional cfg.mountHostNixStore {
        "/nix/store" = {
          device = "/nix/.ro-store";
          fsType = "none";
          options = [ "bind" ];
        };
      }
    );

    fileSystems = config.virtualisation.fileSystems;

    virtualisation.qemu.argv =
      (qemuCommand cfg.package)
      ++ bootModeArgs.${cfg.bootMode}
      ++ [
        "-m"
        (toString config.virtualisation.memorySize)
        "-smp"
        (toString config.virtualisation.cores)
      ]
      ++ (lib.flatten (
        lib.mapAttrsToList (tag: share: [
          "-virtfs"
          "local,path=${share.source},mount_tag=${tag},security_model=${share.securityModel},readonly=on"
        ]) cfg.sharedDirectories
      ))
      ++ lib.flatten (
        lib.mapAttrsToList (
          name:
          { args }:
          [
            "-nic"
            (lib.concatStringsSep "," (args ++ [ "id=${name}" ]))
          ]
        ) cfg.nics
      )
      ++ cfg.extraArgs;

    virtualisation.qemu.sharedDirectories = {
      nix-store = lib.mkIf cfg.mountHostNixStore {
        source = builtins.storeDir;
        # Always mount this to /nix/.ro-store because we never want to actually
        # write to the host Nix Store.
        target = "/nix/.ro-store";
        securityModel = "none";
      };
    };

  };
}
