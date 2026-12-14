# The nvidia sideband directory, as a providers.services rule.
{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.hardware.nvidia;
in
{
  config = lib.mkIf (cfg.enable && config.programs.xorg.enable) {
    providers.services.tmpfiles.rules = [
      # Remove the following log message:
      #    (WW) NVIDIA: Failed to bind sideband socket to
      #    (WW) NVIDIA:     '/var/run/nvidia-xdriver-b4f69129' Permission denied
      #
      # https://bbs.archlinux.org/viewtopic.php?pid=1909115#p1909115
      {
        path = "/run/nvidia-xdriver";
        type.directory = {
          mode = "0770";
          user = "root";
          group = "users";
        };
      }
    ];
  };
}
