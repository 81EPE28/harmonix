# services.mdevd as the providers.devices backend
{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.services.mdevd;
in
{
  options.providers.devices.backend = lib.mkOption {
    type = lib.types.enum [ "mdevd" ];
  };

  config = lib.mkIf cfg.enable {
    providers.devices = {
      backend = "mdevd";
      libudev = pkgs.libudev-zero;

      daemon = "mdevd";

      # mdevd-coldplug waits for every event, so it also serves as the settle
      coldplug = "${cfg.package}/bin/mdevd-coldplug" + lib.optionalString cfg.debug " -v 3";
      settle = null;

      # set by the initrd's `coldplug` run
      initrdSettled = [ "run/coldplug/success" ];
    };
  };
}
