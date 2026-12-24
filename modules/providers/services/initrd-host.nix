# harmonix-initrd as the initrd's PID 1, hosting the initrd's service manager as its child.
# Used unless the backend is providers.services.initrd.selfHosted.
{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.providers.services.initrd;
  emergencyAccess = config.boot.initrd.emergencyAccess;

  harmonixInitrd = "${pkgs.callPackage ../../../pkgs/harmonix-init { }}/bin/harmonix-initrd";

  # the scripts need them before assertions are checked, so fail here
  hosted =
    if cfg.child != null && cfg.stop != null then
      { inherit (cfg) child stop; }
    else
      throw ''
        providers.services.initrd.backend "${toString cfg.backend}" cannot run under harmonix-initrd.
      '';
in
{
  config = lib.mkIf (config.boot.initrd.enable && cfg.backend != null && !cfg.selfHosted) {
    providers.services.initrd = {
      switchCommand = "${harmonixInitrd} done";
      failureCommand = "${harmonixInitrd} rescue";
    };

    boot.initrd.contents = [
      {
        target = "/init";
        source = harmonixInitrd;
      }
      {
        target = "/etc/harmonix-initrd.json";
        source = pkgs.writeText "harmonix-initrd.json" (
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
    ++ cfg.lib.contentsOf "harmonix-initrd" [
      hosted.child
      hosted.stop
    ];
  };
}
