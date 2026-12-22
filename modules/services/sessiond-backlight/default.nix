# sessiond-backlight: sets backlight and LED brightness, as root, for the owner of an active local
# session (session_backlight_v1 on /run/sessiond/backlight.sock), as elogind's SetBrightness
# does. With it, the user needs no group for brightness. pkgs/sessiond-brightness is its client.
{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.services.sessiond-backlight;
in
{
  imports = [ ./providers.services.nix ];

  options.services.sessiond-backlight = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Whether to enable sessiond-backlight, with its client `sessiond-brightness`.
      '';
    };

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.callPackage ./package.nix { sessiond = config.services.sessiond.package; };
      defaultText = lib.literalExpression "sessiond-backlight, built from services.sessiond.package's source";
      description = ''
        The package to use for `sessiond-backlight`.
      '';
    };

    clientPackage = lib.mkOption {
      type = lib.types.package;
      default = pkgs.callPackage ../../../pkgs/sessiond-brightness { };
      defaultText = lib.literalExpression "pkgs/sessiond-brightness";
      description = ''
        The client installed alongside: `sessiond-brightness DEVICE VALUE`, where VALUE is N, N%,
        N%+ or N%-.
      '';
    };

    debug = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Whether to enable debug logging.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    # it asks sessiond whose session a caller is in
    services.sessiond.enable = true;

    environment.systemPackages = [ cfg.clientPackage ];
  };
}
