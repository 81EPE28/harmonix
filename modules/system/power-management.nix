# The cpu frequency governor (nixos' `powerManagement.cpuFreqGovernor`, which
# nixos-apple-silicon sets). Imported explicitly; unset, the kernel chooses.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.powerManagement;
in
{
  options.powerManagement.cpuFreqGovernor = lib.mkOption {
    type = with lib.types; nullOr str;
    default = null;
    example = "schedutil";
    description = ''
      The CPU frequency governor to select at startup, written to every cpu which has a
      `scaling_governor` to write.

      `null` leaves whatever the kernel chose.
    '';
  };

  config = lib.mkIf (cfg.cpuFreqGovernor != null) {
    # no requires: set it as early as possible
    providers.services.units.cpufreq-governor = {
      description = "select the cpu frequency governor";

      requires = [ ];

      type.oneshot.command = toString (
        pkgs.writeShellScript "cpufreq-governor" ''
          set -eu

          for policy in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do
            [ -w "$policy" ] || continue
            echo ${lib.escapeShellArg cfg.cpuFreqGovernor} > "$policy"
          done
        ''
      );
    };
  };
}
