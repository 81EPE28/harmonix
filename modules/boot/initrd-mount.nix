# Stage 1: the units that mount the system's `neededForBoot` filesystems on /sysroot.
{
  config,
  pkgs,
  lib,
  utils,
  ...
}:
let
  cfg = config.boot.initrd;
  targetRoot = "/sysroot";

  # overlay options are paths relative to the final root in stage 2, but the initrd mounts them under /sysroot
  overlayOptionKeys = [
    "lowerdir"
    "upperdir"
    "workdir"
  ];

  # Stage 2 uses paths relative to /, stage 1 mounts them under /sysroot.
  # lowerdir may hold several colon-separated paths:
  #   lowerdir=/a:/b -> lowerdir=/sysroot/a:/sysroot/b
  prefixOverlayOption =
    option:
    let
      key = lib.findFirst (k: lib.hasPrefix (k + "=") option) null overlayOptionKeys;
      value = if key == null then option else lib.removePrefix (key + "=") option;
      paths = map (path: "${targetRoot}${path}") (lib.splitString ":" value);
    in
    if key == null then option else "${key}=${lib.concatStringsSep ":" paths}";

  isBind = fs: lib.elem "bind" fs.options;
  isLoop = fs: lib.elem "loop" fs.options;
  isZfs = fs: fs.fsType == "zfs";
  isSpecial =
    fs:
    lib.elem fs.fsType [
      "proc"
      "sysfs"
      "tmpfs"
      "ramfs"
      "devtmpfs"
      "devpts"
    ];
  isPseudo =
    fs:
    lib.elem fs.fsType [
      "luks"
      "lvm"
    ];

  needsWaitDev =
    fs:
    !(isBind fs)
    && !(isLoop fs)
    && !(isSpecial fs)
    && !(isZfs fs)
    && fs.device != null
    && lib.hasPrefix "/" fs.device;

  poolOf = fs: lib.head (lib.splitString "/" fs.device);

  # "/nix" precedes "/nix/store" but not "/nixos"; "/" precedes everything
  pathIsPrefix = a: b: a == b || a == "/" || lib.hasPrefix (a + "/") b;

  mountable = lib.filter (fs: fs.neededForBoot && !(isPseudo fs)) (lib.attrValues config.fileSystems);

  mountName = fs: "mount-${utils.escapePath fs.mountPoint}";

  # a bind or loop mount's source must be mounted before the mount itself
  parentPaths =
    fs: fs.depends ++ lib.optional (isBind fs) fs.device ++ lib.optional (isLoop fs) fs.device;

  parents =
    fs:
    let
      isParent =
        p:
        p.mountPoint != fs.mountPoint
        && (
          pathIsPrefix p.mountPoint fs.mountPoint || lib.any (pathIsPrefix p.mountPoint) (parentPaths fs)
        );
    in
    map mountName (lib.filter isParent mountable);

  deviceUnits =
    fs:
    if isZfs fs then
      [ "zpool-import-${utils.escapePath (poolOf fs)}" ]
    else if needsWaitDev fs then
      [ (waitDevName fs) ]
    else
      [ ];

  waitDevs = lib.filter (fs: needsWaitDev fs && (fs.neededForBoot || isPseudo fs)) (
    lib.attrValues config.fileSystems
  );
  waitDevName = fs: "wait-dev-${utils.escapePath (if isPseudo fs then fs.device else fs.mountPoint)}";

  # The `luks` unit creates /dev/mapper/<name> only after the passphrase prompt. Start the
  # device wait of a filesystem on such a device after it, so the time to type the passphrase
  # does not count against the wait.
  luksMappers = lib.mapAttrsToList (name: _: "/dev/mapper/${name}") (
    lib.filterAttrs (_: fs: fs.fsType == "luks") config.fileSystems
  );
  producers =
    fs:
    lib.optional (
      cfg.supportedFilesystems.luks.enable && !(isPseudo fs) && lib.elem fs.device luksMappers
    ) "luks";

  waitDevScript =
    fs:
    pkgs.writeScript "${waitDevName fs}" ''
      #!/bin/sh
      # 90s, polled every 0.1s (busybox sleep takes fractions)
      i=0
      while [ "$i" -lt 900 ]; do
        [ -e "${fs.device}" ] && exit 0
        i=$((i + 1))
        sleep 0.1
      done

      echo "${fs.device} did not appear after 90s" >&2
      exit 1
    '';

  mountCommand =
    fs:
    let
      options = if fs.fsType == "overlay" then map prefixOverlayOption fs.options else fs.options;
      opts = lib.concatStringsSep "," (options ++ [ "X-mount.mkdir" ]);
    in
    if isBind fs then
      "mount -o ${opts} ${targetRoot}${fs.device} ${targetRoot}${fs.mountPoint}"
    else if isLoop fs then
      "mount -t ${fs.fsType} -o ${opts} ${targetRoot}${fs.device} ${targetRoot}${fs.mountPoint}"
    else
      "mount -t ${fs.fsType} -o ${opts} ${fs.device} ${targetRoot}${fs.mountPoint}";

  names = map mountName mountable;
in
{
  config = lib.mkIf cfg.enable {
    providers.services.initrd.units = lib.mkMerge [
      (lib.genAttrs' waitDevs (
        fs:
        lib.nameValuePair (waitDevName fs) {
          description = "wait for ${fs.device}";
          requires = [ "kernel-modules" ] ++ config.providers.devices.initrdSettled ++ producers fs;
          type.oneshot.command = toString (waitDevScript fs);
        }
      ))

      (lib.genAttrs' mountable (
        fs:
        lib.nameValuePair (mountName fs) {
          description = "mount ${fs.mountPoint} on ${targetRoot}";
          requires = [
            "kernel-modules"
          ]
          ++ deviceUnits fs
          ++ parents fs
          ++ lib.optional (cfg.fileSystemImportCommands != "") "fs-import";
          type.oneshot.command = mountCommand fs;
        }
      ))

      (lib.mkIf (cfg.fileSystemImportCommands != "") {
        fs-import = {
          description = "boot.initrd.fileSystemImportCommands";
          requires = [ "kernel-modules" ] ++ config.providers.devices.initrdSettled;
          type.oneshot.command = toString (
            pkgs.writeScript "fs-import" ''
              #!/bin/sh
              exec </dev/console >/dev/console 2>&1
              ${cfg.fileSystemImportCommands}
            ''
          );
        };
      })
    ];

    providers.services.initrd.sysroot = names;
    providers.services.initrd.console = lib.optional (cfg.fileSystemImportCommands != "") "fs-import";

    assertions = [
      {
        assertion = lib.length names == lib.length (lib.unique names);
        message = "boot.initrd: neededForBoot filesystems collide after escaping to unit names";
      }
    ];
  };
}
