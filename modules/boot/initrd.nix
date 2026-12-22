{
  config,
  options,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.boot.initrd;

  modulesClosure = pkgs.makeModulesClosure {
    rootModules = config.boot.initrd.availableKernelModules ++ config.boot.initrd.kernelModules;
    kernel = config.system.modulesTree;
    firmware = config.hardware.firmware;
    allowMissing = false;
  };

  fsPackages = lib.unique (
    lib.flatten (
      lib.concatMap (v: lib.optional v.enable v.packages or [ ]) (
        lib.attrValues config.boot.initrd.supportedFilesystems
      )
    )
  );

  initrdPath = pkgs.buildEnv {
    name = "initrd-path";
    paths = cfg.path;
    pathsToLink = [ "/bin" ];
    ignoreCollisions = true;
    postBuild = ''
      # Remove wrapped binaries, they shouldn't be accessible via PATH.
      find $out/bin -maxdepth 1 -name ".*-wrapped" -type l -delete
    '';
  };
in
{
  options.boot.initrd = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Whether to enable the NixOS initial RAM disk (initrd). This may be
        needed to perform some initialisation tasks (like mounting
        network/encrypted file systems) before continuing the boot process.
      '';
    };

    compressor = lib.mkOption {
      default =
        if lib.versionAtLeast config.boot.kernelPackages.kernel.version "5.9" then "zstd" else "gzip";
      defaultText = lib.literalExpression "`zstd` if the kernel supports it (5.9+), `gzip` if not";
      type = with lib.types; either str (functionTo str);
      description = ''
        The compressor to use on the initrd image. May be any of:

        - The name of one of the predefined compressors, see {file}`pkgs/build-support/kernel/initrd-compressor-meta.nix` for the definitions.
        - A function which, given the nixpkgs package set, returns the path to a compressor tool, e.g. `pkgs: "''${pkgs.pigz}/bin/pigz"`
        - (not recommended, because it does not work when cross-compiling) the full path to a compressor tool, e.g. `"''${pkgs.pigz}/bin/pigz"`

        The given program should read data from stdin and write it to stdout compressed.
      '';
      example = "xz";
    };

    compressorArgs = lib.mkOption {
      default = null;
      type = with lib.types; nullOr (listOf str);
      description = "Arguments to pass to the compressor for the initrd image, or null to use the compressor's defaults.";
    };

    prepend = lib.mkOption {
      default = [ ];
      type = lib.types.listOf lib.types.str;
      description = ''
        Other initrd files to prepend to the final initrd we are building.
      '';
    };

    contents = lib.mkOption {
      type =
        with lib.types;
        listOf (submodule {
          options = {
            source = lib.mkOption {
              type = types.path;
            };
            target = lib.mkOption {
              type = with types; nullOr str;
              default = null;
            };
          };
        });
      description = ''
        Contents of the initrd.
      '';
    };

    path = lib.mkOption {
      type = with lib.types; listOf package;
      default = [ ];
      description = ''
        Packages whose `/bin` is linked into the initramfs `PATH`.
      '';
    };

    fileSystemImportCommands = lib.mkOption {
      description = ''
        Lines of shell commands that are run after coldbooting
        the device-manager and before mounting file-systems.
      '';
      type = lib.types.lines;
      default = "";
      example = ''
        vgimport --all
      '';
    };

    emergencyAccess = lib.mkOption {
      type = with lib.types; nullOr (either bool (passwdEntry str));
      default = false;
      description = ''
        Set to `true` for unauthenticated emergency access to the initramfs
        rescue shell, and `false` or `null` for no access.

        Can also be set to a hashed super user password to allow
        authenticated access to the rescue mode.

        When access is denied, harmonix prints the failure reason on console
        and reboots after 10s instead of opening a shell.
      '';
    };

    package = lib.mkOption {
      type = lib.types.package;
      description = "the initrd to use for your system... use a module to build one";
    };
  };

  config = lib.mkMerge [

    {
      warnings = lib.optionals (cfg.fileSystemImportCommands != "") [
        "boot.initrd.fileSystemImportCommands is deprecated; use providers.services.initrd.units instead"
      ];
    }

    # Everything below needs an image. Without one, see modules/boot/root.nix.
    (lib.mkIf cfg.enable {
      # only with an image
      assertions =
        let
          bootFileSystems = lib.filterAttrs (_: fs: fs.neededForBoot) config.fileSystems;
        in
        lib.mapAttrsToList (_: fs: {
          assertion = fs.fsType != "auto";
          message = ''
            fileSystems."${fs.mountPoint}" is needed for boot so `fsType` must be set explicitly.
            The initrd cannot choose filesystem drivers and tools for `fsType = "auto"`.
          '';
        }) bootFileSystems
        ++ lib.mapAttrsToList (_: fs: {
          assertion = fs.fsType == "auto" || options.boot.initrd.supportedFilesystems ? ${fs.fsType};
          message = ''
            fileSystems."${fs.mountPoint}" is needed for boot, but fsType "${fs.fsType}" has no initrd support. Supported types: ${lib.concatStringsSep ", " (lib.attrNames options.boot.initrd.supportedFilesystems)}
          '';
        }) bootFileSystems;

      boot.initrd.supportedFilesystems =
        lib.mapAttrs' (_: v: lib.nameValuePair v.fsType { enable = true; })
          (
            lib.filterAttrs (
              _: fs: fs.neededForBoot && options.boot.initrd.supportedFilesystems ? ${fs.fsType}
            ) config.fileSystems
          );

      boot.initrd.package = pkgs.makeInitrdNG {
        name = "initrd-" + config.boot.kernelPackages.kernel.name or "kernel";
        inherit (cfg) compressor compressorArgs prepend;
        contents = map (
          { source, target }@pair: if target != null then pair else { inherit source; }
        ) cfg.contents;
        symlinks = { };
      };

      boot.initrd.path = [
        pkgs.busybox

        # needed for at least luks on gardendevd, if not more...
        pkgs.util-linux

        # defer to kmod for modprobe binary
        (lib.hiPrio pkgs.kmod)

        # busybox's own `mount` applet doesn't understand `X-mount.mkdir` and other util-linux specific options used below
        (lib.hiPrio pkgs.util-linux.mount)
      ]
      ++ fsPackages;

      boot.initrd.contents = [
        {
          target = "/lib";
          source = "${modulesClosure}/lib";
        }
        {
          target = "/bin";
          source = "${initrdPath}/bin";
        }
        {
          target = "/sbin";
          source = "${initrdPath}/bin";
        }
        {
          target = "/etc/os-release";
          source = pkgs.writeText "os-release" ''
            PRETTY_NAME="harmonix - stage 1"
          '';
        }
        {
          target = "/etc/passwd";
          source = pkgs.writeText "passwd" ''
            root:x:0:0:root:/root:/bin/sh
          '';
        }
        {
          target = "/etc/group";
          source = pkgs.writeText "group" (
            lib.concatStringsSep "\n" (
              lib.concatMap (g: lib.optionals (g.gid != null) [ "${g.name}:x:${toString g.gid}:" ]) (
                lib.attrValues config.users.groups
              )
            )
          );
        }
        {
          target = "/etc/shadow";
          source =
            let
              password =
                if lib.isString cfg.emergencyAccess then
                  cfg.emergencyAccess
                else if cfg.emergencyAccess == true then
                  ""
                else
                  "*";
            in
            pkgs.writeText "shadow" ''
              root:${password}:1:0:99999:7:::
            '';
        }
      ]
      # modprobe blacklists, so stage 1 honours them too
      ++ lib.optional config.programs.modprobe.enable {
        target = "/etc/modprobe.d/00-nixos.conf";
        source = config.environment.etc."modprobe.d/00-nixos.conf".source;
      };
    })
  ];
}
