# harmonix-rc in the initrd, under harmonix-initrd.
{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.providers.services.initrd;
  thin = import ../../providers/services/thin.nix { inherit pkgs lib; };
in
{
  options.providers.services.initrd.backend = lib.mkOption {
    type = with lib.types; nullOr (enum [ "harmonix-rc" ]);
  };

  # not only with the initrd enabled: the units' type reads the readiness
  config = lib.mkIf (cfg.backend == "harmonix-rc") {
    providers.services.initrd = {
      inherit (thin.initrdHostedFor cfg) child stop;
      supportedFeatures.readiness = thin.supportedFeatures.readiness;
    };
  };
}
