{
  config,
  pkgs,
  lib,
  ...
}:
{
  options.xdg.icons = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Whether to install files to support the
        [XDG Icon Theme specification](https://specifications.freedesktop.org/icon-theme-spec/latest).

        This is what puts `/share/icons` on {option}`environment.pathsToLink`, so a machine
        with it off has profiles containing no icon themes at all, whatever was installed
        into them - a per-user profile is a `buildEnv` over that list, not a view of the
        packages. Anything resolving an icon by name, which on a desktop is most things,
        then finds nothing.
      '';
    };

    fallbackCursorThemes = lib.mkOption {
      type = with lib.types; listOf str;
      default = [ ];
      example = [ "Adwaita" ];
      description = ''
        Names of the fallback cursor themes, in order of preference, to be used when no
        other icon source can be found. Empty disables the fallback entirely.
      '';
    };
  };

  config = lib.mkIf config.xdg.icons.enable {
    environment.pathsToLink = [
      "/share/icons"
      "/share/pixmaps"
    ];

    environment.systemPackages = [
      # an empty theme whose index.theme tells toolkits where applications install icons
      pkgs.hicolor-icon-theme
    ]
    ++ lib.optional (config.xdg.icons.fallbackCursorThemes != [ ]) (
      pkgs.writeTextFile {
        name = "fallback-cursor-theme";
        destination = "/share/icons/default/index.theme";
        text = ''
          [Icon Theme]
          Inherits=${lib.concatStringsSep "," config.xdg.icons.fallbackCursorThemes}
        '';
      }
    );

    # The cursor search path. It replaces libXcursor's built-in path, so every location must be
    # listed; home directories first, so the user's themes win. `@{HOME}` and `@{PAM_USER}` are
    # pam_env items (`$HOME` would not expand).
    security.pam.environment.XCURSOR_PATH.default = [
      # written by home-manager's `home.pointerCursor`
      "@{HOME}/.icons"
      "@{HOME}/.local/share/icons"

      # both profile layouts; `use-xdg-base-directories` decides which nix writes
      "@{HOME}/.local/state/nix/profile/share/icons"
      "@{HOME}/.nix-profile/share/icons"

      "/etc/profiles/per-user/@{PAM_USER}/share/icons"
      "/etc/profiles/per-user/@{PAM_USER}/share/pixmaps"

      "/run/current-system/sw/share/icons"
      "/run/current-system/sw/share/pixmaps"
    ];
  };
}
