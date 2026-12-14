# gardendevd as a providers.services unit. Coldplug and settle are in providers.devices.nix.
{
  config,
  lib,
  ...
}:
let
  cfg = config.services.gardendevd;
in
{
  config = lib.mkIf cfg.enable {
    providers.services.units.gardendevd = {
      description = "device event daemon (gardendevd)";

      # the rules gardendevd runs invoke helpers by name. Every implementation gives a unit a
      # PATH now, dinit's is scripted in by its backend, so this says what it wants and no more.
      inherit (cfg) path;

      type.service = {
        command = "${cfg.package}/bin/gardendevd " + lib.escapeShellArgs cfg.extraArgs;

        # what the daemon can do, best first. The contract takes the best of these the
        # implementation can observe; `fork` last is what makes that always resolvable.
        #
        # `gardendevd --help`: `-D <fd>  Readiness notification file descriptor`. Which
        # descriptor is the implementation's business, and it appends it.
        readiness = [
          { s6.flag = "-D"; }
          "fork"
        ];
      };
    };
  };
}
