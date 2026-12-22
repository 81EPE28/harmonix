# how services.acpid runs, as providers.services units
{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.services.acpid;
in
{
  config = lib.mkIf cfg.enable {
    providers.services.units.acpid = {
      description = "acpi daemon";
      requires = [ "tmpfiles-setup" ] ++ config.providers.services.lib.present [ "syslogd" ];

      # `--foreground`, so the process running is the whole of what any backend can observe
      type.service.command = "${pkgs.acpid}/bin/acpid --foreground --netlink";
    };

    # acpid watches /dev/input for input devices (the only source of lid and power button events
    # without ACPI), but gives up on them if the directory is missing when it starts, which it is
    # until the first input device is added. Created up front, every device is picked up as added.
    providers.services.tmpfiles.rules = [
      {
        path = "/dev/input";
        type.directory.mode = "0755";
      }
    ];
  };
}
