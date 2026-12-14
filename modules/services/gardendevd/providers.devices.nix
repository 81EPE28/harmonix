# services.gardendevd as the providers.devices backend
{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.services.gardendevd;
in
{
  options.providers.devices.backend = lib.mkOption {
    type = lib.types.enum [ "gardendevd" ];
  };

  config = lib.mkIf cfg.enable {
    providers.devices = {
      backend = "gardendevd";
      readsUdevRules = true;
      libudev = pkgs.libudev-garden;

      daemon = "gardendevd";

      # trigger only queues events; settle waits for them.
      # A rule helper that never returns (e.g. zfs) blocks settle until the timeout.
      coldplug = "${cfg.package}/bin/gardendevctl trigger -c add -t all";
      settle = "${cfg.package}/bin/gardendevctl settle -t 30";

      # set by the initrd's `gardendevctl@2` run
      initrdSettled = [ "run/gardendevctl:2/success" ];
    };
  };
}
