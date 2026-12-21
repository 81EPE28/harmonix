# finit as the finit backend runs it, in the system and in the initrd.
{
  config,
  pkgs,
  lib,
}:
let
  plymouth = config.programs.plymouth.enable or false;

  # harmonix's early boot plugin
  harmonix-setup = pkgs.callPackage ../../../pkgs/harmonix-setup {
    extraPackages = lib.unique (
      lib.flatten (
        lib.concatMap (v: lib.optional v.enable (v.packages or [ ])) (
          lib.attrValues config.boot.supportedFilesystems
        )
      )
    );
  };
in
(pkgs.finit.override (
  {
    plymouthSupport = plymouth;
  }
  // lib.optionalAttrs plymouth {
    plymouth = config.programs.plymouth.package;
  }
)).overrideAttrs
  (o: {
    configureFlags = o.configureFlags or [ ] ++ [
      "--with-plugin-path=${harmonix-setup}/lib/finit/plugins"

      # synchronous shutdown hooks, for the shutdown script
      "--enable-hook-scripts-plugin=yes"

      # finit resolves a hook point to <this>/<point>, e.g. /etc/finit/hook/sys/shutdown
      "--with-hook-scripts-path=/etc/finit/hook"
    ];
  })
