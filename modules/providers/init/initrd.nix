# PID 1 in the initrd, separate from the initrd's service manager
# (providers.services.initrd.backend).
{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.providers.init.initrd;
  services = config.providers.services.initrd;
  emergencyAccess = config.boot.initrd.emergencyAccess;

  impl = services.implementations.${services.backend} or null;

  finixInitrd = "${pkgs.callPackage ../../../pkgs/finix-init { }}/bin/finix-initrd";

  # the scripts need it before assertions are checked, so fail here
  hosted =
    if impl != null && impl.hosted != null then
      impl.hosted
    else
      throw ''
        providers.services.initrd.backend "${services.backend}" cannot run under
        providers.init.initrd.backend "finix-initrd".
      '';
in
{
  options.providers.init.initrd.backend = lib.mkOption {
    type = lib.types.enum [
      "self"
      "finix-initrd"
    ];
    default = if impl != null && lib.elem "self" impl.inits then "self" else "finix-initrd";
    defaultText = lib.literalMD ''
      `self` if {option}`providers.services.initrd.backend` can be PID 1, `finix-initrd` otherwise
    '';
    description = ''
      PID 1 in the initrd.

      `self` runs the initrd's service manager ({option}`providers.services.initrd.backend`) as
      PID 1. `finix-initrd` runs it as a child, then stops it and switches to the system.
    '';
  };

  config = lib.mkIf (config.boot.initrd.enable && cfg.backend == "finix-initrd") {
    providers.services.initrd = {
      switchCommand = "${finixInitrd} done";
      failureCommand = "${finixInitrd} rescue";
    };

    boot.initrd.contents = [
      {
        target = "/init";
        source = finixInitrd;
      }
      {
        target = "/etc/finix-initrd.json";
        source = pkgs.writeText "finix-initrd.json" (
          builtins.toJSON {
            inherit (hosted) child stop;
            access =
              if lib.isString emergencyAccess then
                "password"
              else if emergencyAccess == true then
                "shell"
              else
                "none";
          }
        );
      }
    ]
    ++ services.lib.contentsOf "finix-initrd" [
      hosted.child
      hosted.stop
    ];
  };
}
