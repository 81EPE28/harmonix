{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.programs.brightnessctl;

  package = pkgs.callPackage ./package.nix { };
in
{
  options.programs.brightnessctl = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Whether to enable [brightnessctl](${pkgs.brightnessctl.meta.homepage}).
      '';
    };

    ledGroup = lib.mkOption {
      type = lib.types.str;
      default = "input";
      example = "video";
      description = ''
        The group given write access to LED brightness (keyboard backlights, among others).
        Backlights always go to `video`.

        The default is upstream's, but `input` can also read every keyboard and mouse, so a user
        added to it for brightness can be keylogged by their own programs. `video` avoids that.
        Applied by the default {option}`programs.brightnessctl.package`.
      '';
    };

    package = lib.mkOption {
      type = lib.types.package;
      default = package.override {
        logindSupport = config.services.elogind.enable;
        udevSupport = config.providers.devices.readsUdevRules;
        inherit (cfg) ledGroup;

        systemdLibs = config.services.elogind.package;
      };
      defaultText = lib.literalExpression ''
        pkgs.brightnessctl.override {
          logindSupport = config.services.elogind.enable;
          udevSupport = config.providers.devices.readsUdevRules;
          inherit (config.programs.brightnessctl) ledGroup;

          systemdLibs = config.services.elogind.package;
        }
      '';
      description = ''
        The package to use for `brightnessctl`.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ cfg.package ];

    providers.devices.rules.packages = [ cfg.package ];
    # mirrors the package's 90-brightnessctl.rules
    providers.devices.rules.attributes = {
      backlight = {
        match.subsystem = "backlight";
        attribute = "brightness";
        group = "video";
        mode = "g+w";
        fallback = true;
      };
      leds = {
        match.subsystem = "leds";
        attribute = "brightness";
        group = cfg.ledGroup;
        mode = "g+w";
        fallback = true;
      };
    };
  };
}
