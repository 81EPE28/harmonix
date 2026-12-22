# sessiond-login1-proxy: a partial org.freedesktop.login1 for sessiond, so programs written for
# logind work against it. Session.SetBrightness, through sessiond-backlight (logind-built
# brightnessctl, for one), and Manager's Can*/Reboot/PowerOff/Suspend/Hibernate, through
# sessiond-power when that runs. No Inhibit, PrepareForSleep or session listing.
{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.services.sessiond-login1-proxy;
in
{
  imports = [
    ./providers.services.nix
    ../sessiond-backlight
  ];

  options.services.sessiond-login1-proxy = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Whether to enable sessiond-login1-proxy, and with it sessiond-backlight.
      '';
    };

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.callPackage ./package.nix { };
      defaultText = lib.literalExpression "sessiond-login1-proxy";
      description = ''
        The package to use for `sessiond-login1-proxy`.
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
    assertions = [
      {
        assertion = !config.services.elogind.enable;
        message = "services.sessiond-login1-proxy and services.elogind both claim org.freedesktop.login1.";
      }
    ];

    services.sessiond.enable = true;
    # SetBrightness goes through it
    services.sessiond-backlight.enable = lib.mkDefault true;

    # the bus policy that lets it own org.freedesktop.login1
    services.dbus.packages = [ cfg.package ];
  };
}
