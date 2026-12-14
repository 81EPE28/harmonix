# The driver symlinks, as providers.services rules.
{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.hardware.graphics;

  # the driver trees the symlinks point at (as in graphics.nix)
  driversEnv = pkgs.buildEnv {
    name = "graphics-drivers";
    paths = [ cfg.package ] ++ cfg.extraPackages;
  };

  driversEnv32 = pkgs.buildEnv {
    name = "graphics-drivers-32bit";
    paths = [ cfg.package32 ] ++ cfg.extraPackages32;
  };
in
{
  config = lib.mkIf cfg.enable {
    providers.services.tmpfiles.rules = [
      {
        path = "/run/opengl-driver";
        type.symlink.argument = "${driversEnv}";
      }
    ]
    ++ lib.optional cfg.enable32Bit {
      path = "/run/opengl-driver-32";
      type.symlink.argument = "${driversEnv32}";
    };
  };
}
