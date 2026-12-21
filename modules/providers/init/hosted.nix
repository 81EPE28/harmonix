# rc.init and rc.shutdown for a minimal PID 1 that runs the service manager as its child.
#
# rc.shutdown receives `reboot` or `poweroff` as $1. It stops the service manager, ends every
# process left, then syncs and reboots. The init does not wait for it, so it is the whole way
# down.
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

  harmonixPower = lib.getExe (pkgs.callPackage ../../../pkgs/harmonix-power { });
in
{
  rcinit = pkgs.writeShellScript "rc.init" ''
    exec ${hosted.child}
  '';

  rcshutdown = pkgs.writeShellScript "rc.shutdown" ''
    ${hosted.stop}

    # Everything left, e.g. what login sessions started: TERM all but PID 1 and this script,
    # wait until no user processes remain (kernel threads and zombies have an empty cmdline),
    # then KILL the rest. Builtins only, so the scan starts no processes.
    kill -s TERM -1 2>/dev/null
    kill -s CONT -1 2>/dev/null
    for _ in {1..50}; do
      left=
      for p in /proc/[0-9]*; do
        pid=''${p#/proc/}
        [ "$pid" = 1 ] || [ "$pid" = $$ ] && continue
        read -r -n 1 -d "" _ < "$p/cmdline" 2>/dev/null && { left=1; break; }
      done
      [ -n "$left" ] || break
      ${lib.getExe' pkgs.coreutils "sleep"} 0.1
    done
    kill -s KILL -1 2>/dev/null

    exec ${harmonixPower} "$1"
  '';

  # every hosting init asserts this
  assertion = {
    assertion = config.providers.services.pid1.hosted != null;
    inherit message;
  };
}
