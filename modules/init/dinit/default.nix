{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.dinit;

  # whether dinit is PID 1, rather than only the user supervisor. The system tree in
  # /etc/dinit.d is only written then.
  isSystemInit = config.providers.services.backend == "dinit";

  format = pkgs.formats.keyValue { };

  envFormat = pkgs.formats.keyValue {
    mkKeyValue = k: v: "${k}=${toString v}";
  };

  # switching is done by providers.services.switch; see providers.services.nix
in
{
  imports = [ ./providers.services.nix ];

  options.dinit = {
    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.dinit;
      defaultText = lib.literalExpression "pkgs.dinit";
      description = ''
        The dinit package to use.
      '';
    };

    user.services = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.submodule (
          { config, name, ... }: {
            imports = [ ./common-options.nix ];

            config.env-file = lib.mkIf (config.environment != { }) (
              envFormat.generate "${name}.env" config.environment
            );
          }
        )
      );
      default = { };
      description = ''
        An attribute set of `dinit` user level services.

        See [upstream documentation](https://davmac.org/projects/dinit/man-pages-html/dinit-service.5.html) for additional details.
      '';
    };

    services = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.submodule (
          { config, name, ... }: {
            imports = [
              ./common-options.nix
              ./system-options.nix
            ];

            config.env-file = lib.mkIf (config.environment != { }) (
              envFormat.generate "${name}.env" config.environment
            );
          }
        )
      );
      default = { };
      description = ''
        An attribute set of `dinit` system level services.

        See [upstream documentation](https://davmac.org/projects/dinit/man-pages-html/dinit-service.5.html) for additional details.
      '';
    };
  };

  config = {
    environment.systemPackages = lib.mkIf (cfg.services != { } || cfg.user.services != { }) [
      cfg.package
    ];

    environment.etc =
      let
        settingsFormat = import ./format.nix { inherit pkgs lib; };
        extraAttrs = [
          "enable"
          "environment"
          "path"
          "boot"
          "default"
        ];

        userTree = lib.mapAttrs' (name: service: {
          name = "dinit.d/user/${name}";
          value.source = settingsFormat.generate name (builtins.removeAttrs service extraAttrs);
        }) (lib.filterAttrs (_: service: service.enable) cfg.user.services);

        systemTree = lib.mapAttrs' (name: service: {
          name = "dinit.d/${name}";
          value.source = settingsFormat.generate name (builtins.removeAttrs service extraAttrs);
        }) (lib.filterAttrs (_: service: service.enable) cfg.services);
      in
      userTree
      // systemTree
      // lib.optionalAttrs isSystemInit {
        "dinit.d/boot".source = settingsFormat.generate "boot" {
          type = "internal";
          "depends-on.d" = "boot.d";
          "waits-for" = [ "default" ];
        };
        "dinit.d/boot.d/.keep".text = "";
      }
      // lib.optionalAttrs isSystemInit {
        "dinit.d/default".source = settingsFormat.generate "default" {
          type = "internal";
          "waits-for.d" = "default.d";
        };
        "dinit.d/default.d/.keep".text = "";
      };

    # Only when dinit is PID 1. User trees live in /etc/dinit-user/<name>.
    system.activation.scripts.dinitBootD = lib.mkIf isSystemInit {
      deps = [ "etc" ];
      text = ''
        boot_d="/etc/dinit.d/boot.d"
        find "$boot_d" -maxdepth 1 -type l -exec rm -f {} +
      ''
      + lib.concatMapStrings (name: "ln -sf ../${name} $boot_d/${name}\n") (
        lib.attrNames (lib.filterAttrs (_: s: s.boot) cfg.services)
      );
    };
    system.activation.scripts.dinitDefaultD = lib.mkIf isSystemInit {
      deps = [ "etc" ];
      text = ''
        default_d="/etc/dinit.d/default.d"
        find "$default_d" -maxdepth 1 -type l -exec rm -f {} +
      ''
      + lib.concatMapStrings (name: "ln -sf ../${name} $default_d/${name}\n") (
        lib.attrNames (lib.filterAttrs (_: s: s.default) cfg.services)
      );
    };
  };
}
