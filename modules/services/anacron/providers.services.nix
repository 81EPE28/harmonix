# what anacron puts in place, as providers.services rules and units
{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.services.anacron;
in
{
  config = lib.mkIf cfg.enable {
    providers.services.tmpfiles.rules = [
      {
        path = "/var/spool/anacron";
        type.directory.mode = "0755";
      }
    ];
  };
}
