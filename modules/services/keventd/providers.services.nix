# services.keventd as providers.services units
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
  config = lib.mkIf cfg.enable {
    providers.services.units.keventd = {
      description = "device event daemon (keventd)";

      # helpers called by the rules are run by name
      inherit (cfg) path;

      # the rules' source, so a change restarts the daemon
      type.service.reloadTriggers = [ cfg.rules ];

      type.service = {
        command = "${config.finit.package}/libexec/finit/keventd ${lib.escapeShellArgs cfg.extraArgs}";

        # up once running
        readiness = "fork";
      };
    };
  };
}
