# Booting without an initrd (`boot.initrd.enable = false`): the kernel mounts `/` from `root=`
# and runs the init.
#
# The kernel must have the root's drivers built in (`boot.kernel.builtinFilesystems`). Nothing
# that needs setting up first (LUKS, LVM, ZFS) can be mounted before init. The assertions
# below enforce this.
{
  config,
  lib,
  ...
}:
let
  root = config.fileSystems."/" or null;

  # the kernel takes these as flags of its own rather than as part of `rootflags`, and
  # `defaults` means nothing to it at all
  ownFlags = [
    "defaults"
    "ro"
    "rw"
  ];

  # Flags mount(8) handles but the kernel rejects as `rootflags` data (EINVAL), e.g.
  # `noatime`. With a tmpfs root, harmonix-init remounts the store with all options anyway.
  notData =
    opt:
    lib.elem opt [
      "atime"
      "noatime"
      "diratime"
      "nodiratime"
      "relatime"
      "norelatime"
      "strictatime"
      "nostrictatime"
      "suid"
      "nosuid"
      "dev"
      "nodev"
      "exec"
      "noexec"
      "auto"
      "noauto"
      "nofail"
      "user"
      "nouser"
      "users"
      "owner"
      "group"
      "_netdev"
    ]
    || lib.hasPrefix "x-" opt
    || lib.hasPrefix "X-" opt
    || lib.hasPrefix "comment=" opt;

  # The store's path on the `root=` device, used to write `init=`. With a tmpfs root the kernel
  # mounts the store's filesystem, where the store may not be at /nix/store: `subvol=@nix`
  # mounted at /nix puts it at /store.
  #
  # Only `init=` uses this; harmonix-init reads the real path from harmonix-init.json.
  storeOnDevice =
    if virtualRoot && kernelRoot != null then
      lib.removePrefix (lib.removeSuffix "/" kernelRoot.mountPoint) builtins.storeDir
    else
      builtins.storeDir;

  # `rootflags`: the mount's options minus those the kernel takes as flags. The kernel's mount
  # is not remounted, so options like `subvol=` must be set from the start.
  rootflags =
    if kernelRoot == null then
      [ ]
    else
      lib.filter (opt: !(lib.elem opt ownFlags) && !(notData opt)) kernelRoot.options;

  # root= must be a PARTUUID. The kernel parses it before udev exists, and device nodes such as
  # nvme0n1 can swap between boots. /dev/disk/by-partuuid/X is translated.
  partuuidOf =
    d:
    if d == null then
      null
    else if lib.hasPrefix "PARTUUID=" d then
      lib.removePrefix "PARTUUID=" d
    else if lib.hasPrefix "/dev/disk/by-partuuid/" d then
      lib.removePrefix "/dev/disk/by-partuuid/" d
    else
      null;

  # Other names for devices. A root written as e.g. /dev/disk/by-uuid/... resolves to the
  # by-partuuid name in the same group.
  aliasesFor =
    d:
    let
      group = lib.filter (names: lib.elem d names) config.boot.deviceAliases;
    in
    lib.unique (lib.concatLists group);

  # what the root is finally called: its own PARTUUID, or the one its aliases name.
  resolved =
    if kernelRoot == null || kernelRoot.device == null then
      null
    else
      let
        own = partuuidOf kernelRoot.device;
        aliased = lib.findFirst (u: u != null) null (map partuuidOf (aliasesFor kernelRoot.device));
        uuid = if own != null then own else aliased;
      in
      if uuid == null then null else "PARTUUID=${uuid}";

  device = resolved;

  # What the kernel mounts as `/`. With a tmpfs root, the filesystem holding the store;
  # harmonix-init then pivots to the tmpfs.
  kernelRoot =
    if !virtualRoot then
      root
    else
      let
        # `/` is excluded, or a tmpfs root would match itself
        holders = lib.filter (fs: fs.mountPoint != "/" && lib.hasPrefix fs.mountPoint "/nix/store") (
          lib.attrValues config.fileSystems
        );
      in
      lib.foldl' (
        a: b: if a == null || lib.stringLength b.mountPoint > lib.stringLength a.mountPoint then b else a
      ) null holders;

  params = [
    "root=${device}"
  ]
  ++ lib.optional (kernelRoot.fsType != "auto") "rootfstype=${kernelRoot.fsType}"
  ++ lib.optional (rootflags != [ ]) "rootflags=${lib.concatStringsSep "," rootflags}"

  # Read-write from the start: activation runs first and writes /etc.
  ++ [ (if lib.elem "ro" kernelRoot.options then "ro" else "rw") ]

  # Always `rootwait`: built-in drivers may not have finished probing the disk.
  ++ [ "rootwait" ];

  # filesystems that need setting up before mounting (luks, lvm, ...), which takes a stage 1
  assembled = lib.filter (
    fs:
    lib.elem fs.fsType [
      "luks"
      "lvm"
      "zfs"
      "mdraid"
    ]
    || lib.elem "_netdev" (fs.options or [ ])
  ) early;

  # filesystems expecting an fsck, which this path cannot run. Excludes the types the mount
  # generator skips, such as tmpfs.
  neverChecked = [
    "none"
    "auto"
    "overlay"
    "bindfs"
    "iso9660"
    "udf"
    "btrfs"
    "zfs"
    "bcachefs"
    "tmpfs"
    "ramfs"
    "9p"
    "virtiofs"
    "nfs"
    "nfs4"
    "cifs"
    "vboxsf"
  ];

  unchecked = lib.filter (fs: !fs.noCheck && !(lib.elem fs.fsType neverChecked)) early;

  # a name udev makes, which does not exist yet on this path
  udevPath = d: d != null && lib.hasPrefix "/dev/disk/by-" d;

  # everything `mount -a` mounts: all but the root
  fstabMounts = lib.filter (fs: fs.mountPoint != "/") (lib.attrValues config.fileSystems);

  # named by a symlink udev has not made yet
  lateNamed = lib.filter (fs: udevPath fs.device) fstabMounts;

  # named by a device node such as /dev/nvme1n1p1, whose order can change between boots
  byNode = lib.filter (
    fs:
    blockFs fs
    && fs.device != null
    && lib.hasPrefix "/dev/" fs.device
    && !(lib.hasPrefix "/dev/disk/" fs.device)
    && !(lib.hasPrefix "/dev/mapper/" fs.device)
  ) fstabMounts;

  # filesystems harmonix-init mounts must be named by PARTUUID, as root= must (block devices only)
  notBlock = [
    "none"
    "tmpfs"
    "ramfs"
    "overlay"
    "bindfs"
    "proc"
    "sysfs"
    "devtmpfs"
    "devpts"
    "mqueue"
    "cgroup2"
    "9p"
    "virtiofs"
    "nfs"
    "nfs4"
    "cifs"
    "vboxsf"
  ];
  blockFs = fs: !(lib.elem fs.fsType notBlock) && !(lib.elem "bind" (fs.options or [ ]));
  notByPartuuid = lib.filter (
    fs: blockFs fs && !(lib.hasPrefix "PARTUUID=" (toString fs.device))
  ) early;

  early = lib.filter (fs: fs.neededForBoot && fs.mountPoint != "/") (
    lib.attrValues config.fileSystems
  );

  # a root the kernel cannot mount from root=, such as a tmpfs
  virtualRoot =
    root != null
    && lib.elem root.fsType [
      "tmpfs"
      "ramfs"
    ];
in
{
  # Internal: the fsType `root=` names, or null. Read by boot/kernel.nix.
  options.boot.kernelRootFsType = lib.mkOption {
    type = lib.types.nullOr lib.types.str;
    default = null;
    internal = true;
    description = ''
      The `fsType` of the filesystem passed as `root=`, or null if none. With a tmpfs `/`,
      this is the filesystem holding the store.
    '';
  };

  # Internal: where `init=` finds the store on the `root=` device. The bootspec and qemu's
  # direct boot both read it.
  options.boot.kernelStorePath = lib.mkOption {
    type = lib.types.str;
    default = builtins.storeDir;
    internal = true;
    description = ''
      The store's path on the filesystem the kernel mounts as `/`; the prefix of `init=`.

      `builtins.storeDir`, except without an initrd and with a tmpfs `/`: then it is relative
      to the store filesystem's mountpoint, e.g. `/store` for a filesystem at /nix.
    '';
  };

  options.boot.deviceAliases = lib.mkOption {
    type = with lib.types; listOf (listOf str);
    default = [ ];
    example = [
      [
        "/dev/disk/by-uuid/430c366d-f6d8-4592-a26a-561a29d94de1"
        "/dev/disk/by-partuuid/29ad721d-590e-42c4-86cb-6a21085b6795"
      ]
    ];
    description = ''
      Groups of names for the same block device, e.g. from
      `lsblk -o NAME,PATH,PARTUUID,UUID`.

      Without an initrd the kernel needs the root as `PARTUUID=`. If the root is named another
      way, such as `/dev/disk/by-uuid/...`, a group containing its `/dev/disk/by-partuuid/...`
      name resolves it. Groups without a partuuid resolve nothing.

      Only used without an initrd.
    '';
  };

  # Direct boot: no initrd, but a kernel. Containers have neither.
  config = lib.mkIf (config.boot.kernel.enable && !config.boot.initrd.enable) {
    # no root= without a resolved device; the assertions report that
    boot.kernelParams = lib.mkIf (kernelRoot != null && device != null) params;

    boot.kernelRootFsType = lib.mkIf (kernelRoot != null) kernelRoot.fsType;

    boot.kernelStorePath = storeOnDevice;

    # fsck needs the filesystem unmounted, which only an initrd offers
    fileSystems."/".noCheck = lib.mkDefault true;

    # Mount /run as a tmpfs before activation writes to it. Otherwise /run/current-system lands
    # on the root filesystem, and finit's cleanup later follows that link into the store and
    # deletes the running system. Skipped if /run is already a mountpoint.
    #
    # /run/lock as well, with a size limit; finit skips mounting it once /run exists.
    system.activation.scripts.runTmpfs = ''
      if ! mountpoint -q /run; then
        mkdir -p /run
        mount -t tmpfs -o mode=0755,nosuid,nodev,noexec,relatime tmpfs /run
      fi

      if ! mountpoint -q /run/lock; then
        mkdir -p /run/lock
        # sticky, unlike finit's 0777, so users cannot remove each other's locks
        mount -t tmpfs -o mode=1777,size=5m,nosuid,nodev,noexec,relatime tmpfs /run/lock
      fi
    '';

    # loaded by the running system, as there is no stage 1. Modules the root needs must be
    # built into the kernel (see the assertion below).
    boot.kernelModules = config.boot.initrd.kernelModules;

    assertions = [
      {
        assertion = virtualRoot || root != null;
        message = ''
          boot.initrd.enable is false, so the kernel mounts the root filesystem itself and
          has to be told which one. Declare fileSystems."/".
        '';
      }

      {
        assertion = kernelRoot == null || resolved != null;
        message = ''
          boot.initrd.enable is false, so the kernel mounts ${kernelRoot.mountPoint} itself, from
          the root= on its command line - and fileSystems."${kernelRoot.mountPoint}".device is ${toString kernelRoot.device}, which is not a PARTUUID.

          With no initrd, the partition has to be named by its PARTUUID and nothing else:

            - a device node such as /dev/nvme0n1p2 is the order the disks were found in this
              boot. NVMe drives probe in parallel and trade names between boots, and the
              machine then mounts - or fails to mount - a partition on the other disk.
            - a filesystem UUID or label, or any other /dev/disk/by-* link, needs udev or
              blkid, and nothing has run either when the kernel reads root=.

          Write it as PARTUUID=<uuid> (or /dev/disk/by-partuuid/<uuid>). `lsblk -o
          NAME,PARTUUID,FSTYPE,MOUNTPOINTS` lists them. Or list the partuuid link among the
          device's other names in boot.deviceAliases, or set boot.initrd.enable = true.
        '';
      }

      # the tmpfs root's one prerequisite
      {
        assertion = !virtualRoot || kernelRoot != null;
        message = ''
          fileSystems."/" is ${root.fsType} and boot.initrd.enable is false, so the kernel has
          nothing it can mount as a root: a tmpfs has no device to name and nothing to populate
          it with.

          What it is given instead is the filesystem holding the store, and harmonix-init pivots to
          the declared tmpfs once it is running - but no fileSystems entry covers /nix/store, so
          there is nothing to name and nothing for the binary to be run out of.

          Give the store a filesystem of its own, or enable the initrd so a stage builds the root.
        '';
      }

      # and it has to be mounted again once the pivot is done
      {
        assertion = !virtualRoot || kernelRoot == null || kernelRoot.neededForBoot;
        message = ''
          fileSystems."${kernelRoot.mountPoint}" holds the store and boot.initrd.enable is false,
          so the kernel mounts it to find the init - and then harmonix-init pivots to the declared
          tmpfs, which takes that mount with it. Nothing would put the store back.

          What the kernel mounted is scaffolding: it is there so `init=` resolves, it is detached
          once the pivot is done, and it is not mounted where the machine asked for it - it is
          `/`, not ${kernelRoot.mountPoint}. Putting it there is this entry's job, and
          harmonix-init makes it from the list of filesystems marked neededForBoot - which this one
          is not, so the list would not contain it and the pivot would land on an empty tmpfs with
          no store under it.

          Set fileSystems."${kernelRoot.mountPoint}".neededForBoot = true. On a machine whose
          store is its root this is implicit; on one whose root is a tmpfs it has to be said.
        '';
      }

      # neededForBoot is allowed: harmonix-init mounts these before activation.
      {
        assertion = assembled == [ ];
        message = ''
          boot.initrd.enable is false, so the only things that exist before the init are the root
          the kernel mounted and the mounts harmonix-init makes from it. ${
            lib.concatMapStringsSep ", " (fs: "${fs.mountPoint} (${fs.fsType})") assembled
          } ${
            if lib.length assembled == 1 then "needs" else "need"
          } assembling first, which is what a stage 1 is for: unlocking a volume, assembling an
          array, importing a pool, bringing up a network.

          Set boot.initrd.enable = true. harmonix-init mounts a filesystem; it does not construct one.
        '';
      }

      # and fsck, which cannot happen at all on this path
      {
        assertion = unchecked == [ ];
        message = ''
          boot.initrd.enable is false, so ${lib.concatMapStringsSep ", " (fs: fs.mountPoint) unchecked} ${
            if lib.length unchecked == 1 then
              "is marked neededForBoot and expects"
            else
              "are marked neededForBoot and expect"
          } to be checked, and there is no moment at which that
          could happen. An initrd is where a root gets checked, being the one point at which the
          filesystem is present and not yet mounted; here the first thing to touch it mounts it.

          Set noCheck = true to say so out loud, or enable the initrd so there is something to do
          the checking.
        '';
      }

      # the devices fstab names, which nothing has made yet
      {
        assertion = lateNamed == [ ];
        message = ''
          boot.initrd.enable is false, so ${
            lib.concatMapStringsSep ", " (fs: "${fs.mountPoint} (${toString fs.device})") lateNamed
          } ${
            if lib.length lateNamed == 1 then "is" else "are"
          } mounted by `mount -a` once the init is running - and nothing has run udev by then.
          /dev/disk/by-* is a symlink udev makes, so the mount fails exactly as a missing device
          does.

          It takes the whole boot with it, which is why this is an error and not a warning.
          `mount -a` is one task for every filesystem, so one entry failing fails all of them;
          the sysinit barrier waits on that task for ever, and a machine which never reaches
          sysinit never starts a logger - so the only record of why is on the console, if anyone
          is watching.

          mount(8) resolves these itself, through libblkid, which reads the disk rather than
          looking in /dev:

            /dev/disk/by-partuuid/X   ->  PARTUUID=X
            /dev/disk/by-partlabel/X  ->  PARTLABEL=X
            /dev/disk/by-uuid/X       ->  UUID=X
            /dev/disk/by-label/X      ->  LABEL=X

          by-id, by-path and by-diskseq have no equivalent - they describe what the hardware says
          about itself, which is udev's knowledge and not the disk's - so those have to name the
          device node instead.
        '';
      }

      # and the rest of the block devices, which `mount -a` reaches later and can resolve
      # mount(8)'s tags for - but not a node that names a different disk this boot
      {
        assertion = byNode == [ ];
        message = ''
          ${lib.concatMapStringsSep ", " (fs: "${fs.mountPoint} (${toString fs.device})") byNode} ${
            if lib.length byNode == 1 then "is" else "are"
          } named by device node, which on this machine is the order the disks were found in
          this boot. NVMe drives probe in parallel and trade names between boots, so the same
          line mounts a partition on the other disk - or fails to mount anything.

          boot.initrd.enable is false, so none of these is mounted until `mount -a` runs, and
          mount(8) resolves tags itself: write PARTUUID=<uuid>, or UUID=<uuid> or LABEL=<name>
          for the filesystem. `lsblk -o NAME,PARTUUID,UUID,LABEL,MOUNTPOINTS` lists them.
        '';
      }

      # and the devices harmonix-init mounts before the init runs
      {
        assertion = notByPartuuid == [ ];
        message = ''
          ${lib.concatMapStringsSep ", " (fs: "${fs.mountPoint} (${toString fs.device})") notByPartuuid} ${
            if lib.length notByPartuuid == 1 then "is" else "are"
          } neededForBoot and boot.initrd.enable is false, so harmonix-init mounts ${
            if lib.length notByPartuuid == 1 then "it" else "them"
          } before the init runs - and on this path a partition is named by PARTUUID=<uuid> and
          nothing else.

          A device node such as /dev/nvme0n1p2 names whichever partition is enumerated there
          this boot, and NVMe drives trade names between boots. A filesystem UUID or label, or
          a /dev/disk/by-* link, needs udev or blkid, which are not running yet. harmonix-init
          resolves a PARTUUID by reading the partition tables itself.

          Write the device as PARTUUID=<uuid>. `lsblk -o NAME,PARTUUID,FSTYPE,MOUNTPOINTS`
          lists them. If the entry does not have to exist before the init runs, drop
          neededForBoot instead, and `mount -a` resolves any of mount(8)'s forms later on.
        '';
      }
    ];
  };
}
