# harmonix-rc in the initrd, under harmonix-initrd. Always present: it is the initrd's service manager
# when the system's cannot run there.
{
  config,
  pkgs,
  lib,
  ...
}:
let
  thin = import ./thin.nix { inherit pkgs lib; };
in
{
  providers.services.initrd.implementations.harmonix-rc = {
    supportedFeatures.readiness = thin.supportedFeatures.readiness;
    inits = [ "harmonix-initrd" ];
    hosted = thin.initrdHostedFor config.providers.services.initrd;
  };
}
