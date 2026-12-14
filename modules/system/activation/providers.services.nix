# The base filesystem layout, as providers.services rules.
{
  config,
  pkgs,
  lib,
  ...
}:
{
  config = {
    providers.services.tmpfiles.rules = lib.mkBefore (
      map
        (path: {
          type = "directory";
          inherit path;
        })
        [
          "/etc"
          "/run"
          "/var"
          "/var/cache"
          "/var/db"
          "/var/empty"
          "/var/lib"
          "/var/log"
          "/var/spool"
        ]
      ++ [
        # world-writable and sticky
        {
          path = "/tmp";
          type.directory.mode = "1777";
        }

        {
          path = "/var/run";
          type.symlink.argument = "/run";
        }
      ]
    );
  };
}
