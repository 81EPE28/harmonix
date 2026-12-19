# finix-rc in the initrd, under finix-initrd. Always present: it is the initrd's service manager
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
  providers.services.initrd.implementations.finix-rc = {
    supportedFeatures.readiness = thin.supportedFeatures.readiness;
    inits = [ "finix-initrd" ];
    hosted = thin.initrdHostedFor config.providers.services.initrd;
  };
}
