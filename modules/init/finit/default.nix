{ lib, ... }:
let
  removed =
    path: replacement:
    lib.mkRemovedOptionModule path "finit is configured through providers.services; use ${replacement}.";

  stanzas = "providers.services.units";
in
{
  imports = [
    ./initrd.nix
    ./providers.services.nix

    (lib.mkRemovedOptionModule [ "finit" "enable" ] ''
      Set providers.services.backend = "finit" instead.
    '')
    (lib.mkRemovedOptionModule [ "finit" "package" ] ''
      Override pkgs.finit with an overlay instead.
    '')
    (removed [ "finit" "services" ] stanzas)
    (removed [ "finit" "tasks" ] stanzas)
    (removed [ "finit" "run" ] stanzas)
    (removed [ "finit" "sysv" ] stanzas)
    (removed [ "finit" "ttys" ] "services.getty")
    (removed [ "finit" "environment" ] "${stanzas}.<name>.environment")
    (removed [ "finit" "path" ] "${stanzas}.<name>.path")
    (removed [ "finit" "tmpfiles" "rules" ] "providers.services.tmpfiles.rules")
    (removed [ "finit" "tmpfiles" "clean" ] "providers.scheduler.tasks")
    (removed [ "finit" "readiness" ] "${stanzas}.<name>.type.service.readiness")
    (removed [ "finit" "runlevel" ] stanzas)
    (removed [ "finit" "cgroups" ] stanzas)
    (removed [ "finit" "rlimits" ] stanzas)
    (removed [ "finit" "settings" ] stanzas)
    (removed [ "boot" "initrd" "finit" ] "providers.services.initrd.units")
  ];
}
