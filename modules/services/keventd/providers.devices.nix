# services.keventd as the providers.devices backend
{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.services.keventd;
in
{
  options.providers.devices.backend = lib.mkOption {
    type = lib.types.enum [ "keventd" ];
  };

  config = lib.mkIf cfg.enable {
    providers.devices = {
      backend = "keventd";
      readsUdevRules = true;
      libudev = pkgs.libudev-zero;

      daemon = "keventd";

      # keventd -c coldplugs on start
      coldplug = null;
      settle = "${config.finit.package}/libexec/finit/keventd -S -t 30";

      initrdSettled = [ "service/keventd/ready" ];
    };
  };
}
