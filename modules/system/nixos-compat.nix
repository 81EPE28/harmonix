# provides compatibility options so a finix system can be built with `nixos-rebuild`
{
  config,
  pkgs,
  lib,
  ...
}:
{
  options.system.build = lib.mkOption {
    internal = true;
    default = { };

    type = lib.types.submodule {
      freeformType = lib.types.lazyAttrsOf lib.types.anything;

      options = {
        nixos-rebuild = lib.mkOption {
          type = lib.types.package;
          default = pkgs.nixos-rebuild-ng;
          internal = true;
        };

        toplevel = lib.mkOption {
          type = lib.types.anything;
          default = config.system.topLevel;
          internal = true;
        };
      };
    };
  };

  # in nixos's vocabulary, so nixos tooling can read it. deploy-rs reads
  # `boot.loader.systemd-boot.enable`, and a missing attribute is an eval error.
  options.boot.loader.systemd-boot.enable = lib.mkOption {
    type = lib.types.bool;
    default = false;
    internal = true;
    description = ''
      Always false: finix does not boot through systemd-boot. Declared so that
      tools written against nixos can read it and find out.
    '';
  };
}
