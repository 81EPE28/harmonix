# The directories a machine's users need, as providers.services rules.
{
  config,
  pkgs,
  lib,
  ...
}:
{
  config = {
    # `mkOrder 400`: /home and home directories come before the base layout's `mkBefore` rules
    providers.services.tmpfiles.rules = lib.mkOrder 400 (
      [
        {
          type = "directory";
          path = "/home";
        }
      ]
      ++
        lib.mapAttrsToList
          (username: opts: {
            path = opts.home;
            type.directory = {
              mode = "0700";
              user = opts.name;
              inherit (opts) group;
            };
          })
          (
            lib.filterAttrs (
              _: opts: opts.enable && opts.createHome && opts.home != "/var/empty"
            ) config.users.users
          )
    );
  };
}
