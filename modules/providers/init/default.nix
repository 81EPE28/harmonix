# PID 1, separate from the service manager (providers.services).
#
# A service manager offers `providers.services.pid1.exec` (it can be PID 1 itself) and/or
# `providers.services.pid1.hosted` (it can run under another PID 1). The init backend picks one
# and resolves `exec` and `shutdownCommands`, which harmonix-init and `poweroff`/`reboot` use.
{
  config,
  lib,
  ...
}:
let
  cfg = config.providers.init;
  services = config.providers.services;

  mkCommand =
    name: what:
    lib.mkOption {
      type = lib.types.str;
      internal = true;

      # a clearer error than the module system's "no value defined"
      default = throw ''
        providers.init.backend is "${cfg.backend}" and providers.services.backend is
        "${services.backend}", which give no way to ${what}.
      '';

      description = "The command that asks PID 1 to ${what}.";
    };
in
{
  imports = [ ./initrd.nix ];

  options.providers.init = {
    backend = lib.mkOption {
      type = lib.types.enum [ "self" ];
      default = "self";
      description = ''
        The program that runs as PID 1.

        `self` runs the service manager ({option}`providers.services.backend`) as PID 1. Other
        backends are minimal inits that run the service manager as their child, e.g. `sinit`.
      '';
    };

    exec = lib.mkOption {
      type = with lib.types; nullOr (listOf str);
      default = null;
      internal = true;
      description = "The argv harmonix-init execs as PID 1, set by the selected backend.";
    };

    shutdownCommands = {
      poweroff = mkCommand "poweroff" "power the machine off";
      reboot = mkCommand "reboot" "reboot the machine";
      halt = mkCommand "halt" "halt the machine";
    };
  };

  config = lib.mkIf (cfg.backend == "self") {
    providers.init.exec = services.pid1.exec;
    providers.init.shutdownCommands = services.pid1.shutdownCommands;

    assertions = [
      {
        assertion = services.backend == "none" || services.pid1.exec != null;
        message = ''
          providers.services.backend "${services.backend}" cannot be PID 1 itself. Set
          providers.init.backend to an init that can run it, e.g. "sinit".
        '';
      }
    ];
  };
}
