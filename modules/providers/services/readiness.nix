# `waitFor` readiness as commands that block until the unit is up, using harmonix-wait
# (pkgs/harmonix-wait).
#
# Backends use these where they have no native mechanism. Modules get them as
# `providers.services.lib.waitFor`.
{
  pkgs,
  lib,
}:
let
  harmonixWait = lib.getExe (pkgs.callPackage ../../../pkgs/harmonix-wait { });

  # Paths with whitespace are refused: dinit splits commands on whitespace.
  arg =
    name: path:
    if builtins.match ".*[[:space:]].*" path != null then
      throw "providers.services.units.${name}: readiness path '${path}' contains whitespace, which cannot survive a backend's command line"
    else
      path;
in
rec {
  # Blocks until `path` exists. Keep the trailing newline: callers concatenate these with no
  # separator.
  waitForPath = path: "${harmonixWait} path ${arg "<latch>" path}\n";

  # `providers.services.lib.waitFor`. No `check`: its command already does the waiting.
  waitFor = waitForNamed "<waitFor>";

  # `name` appears in the error for a bad path
  waitForNamed = name: {
    path = path: "${harmonixWait} path ${arg name path}";
    socket = path: "${harmonixWait} socket ${arg name path}";
    pidfile = file: "${harmonixWait} pidfile ${arg name file}";
    inherit bus;
  };

  # Blocks until `busName` has an owner on the system bus. For daemons reached over D-Bus, which
  # have no socket of their own: the bus's socket is up before they are.
  bus =
    busName:
    toString (
      pkgs.writeShellScript "wait-for-${busName}" ''
        until ${lib.getExe' pkgs.dbus "dbus-send"} --system --print-reply \
            --dest=org.freedesktop.DBus /org/freedesktop/DBus \
            org.freedesktop.DBus.GetNameOwner string:${lib.escapeShellArg busName} \
            >/dev/null 2>&1; do
          ${lib.getExe' pkgs.coreutils "sleep"} 0.1
        done
      ''
    );

  # null for kinds that need no command
  scriptFor =
    name: readiness:
    let
      kind = lib.head (lib.attrNames readiness);
      spec = readiness.waitFor or null;
      wait = if spec == null then null else lib.head (lib.attrNames spec);
      named = waitForNamed name;
    in
    if kind != "waitFor" then
      null

    else if wait == "check" then
      spec.check.command

    else if wait == "socket" then
      named.socket spec.socket.path

    else if wait == "pidfile" then
      named.pidfile spec.pidfile.file

    else
      named.path spec.path.path;
}
