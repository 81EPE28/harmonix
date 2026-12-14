# rc.init and rc.shutdown for a minimal PID 1 that runs the service manager as its child.
#
# rc.shutdown receives `reboot` or `poweroff` as $1. It stops the service manager, then syncs and
# reboots: the init does not wait for it, so it is the whole way down.
{
  config,
  pkgs,
  lib,
}:
let
  message = ''
    providers.services.backend "${config.providers.services.backend}" cannot run under
    providers.init.backend "${config.providers.init.backend}": it does not offer
    providers.services.pid1.hosted. Use providers.init.backend = "self".
  '';

  # the scripts need it before assertions are checked, so fail here with the same message
  hosted =
    if config.providers.services.pid1.hosted != null then
      config.providers.services.pid1.hosted
    else
      throw message;

  finixReboot = lib.getExe (pkgs.callPackage ../../../pkgs/finix-reboot { });
in
{
  rcinit = pkgs.writeShellScript "rc.init" ''
    exec ${hosted.child}
  '';

  rcshutdown = pkgs.writeShellScript "rc.shutdown" ''
    ${hosted.stop}
    exec ${finixReboot} "$1"
  '';

  # every hosting init asserts this
  assertion = {
    assertion = config.providers.services.pid1.hosted != null;
    inherit message;
  };
}
