{
  config,
  lib,
  ...
}:
let
  cfg = config.hardware.i2c;
in
{
  options.hardware.i2c = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Whether to enable support for `i2c` devices. Access to these devices is granted
        to users in the {option}`hardware.i2c.group` group.
      '';
    };

    group = lib.mkOption {
      type = lib.types.str;
      default = "i2c";
      description = ''
        Group to own the `/dev/i2c-*` devices.

        ::: {.note}
        If you want non-`root` users to be able to access these `i2c` devices, add
        them to this group.
        :::

        ::: {.note}
        If left as the default value this group will automatically be created
        on system activation, otherwise you are responsible for
        ensuring the group exists before system activation has completed.
        :::
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    boot.kernelModules = [ "i2c-dev" ];

    users.groups = lib.mkIf (cfg.group == "i2c") {
      i2c = { };
    };

    # group members and seat users
    providers.devices.rules.nodes.i2c = {
      match.kernel = "i2c-[0-9]*";
      inherit (cfg) group;
      mode = "0660";
      tags = [ "uaccess" ];
    };
  };
}
