{
  modules,
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.services.lix-daemon;
in
{
  imports = [
    modules.nix-daemon
    (lib.mkAliasOptionModule [ "services" "lix-daemon" ] [ "services" "nix-daemon" ])
  ];

  config = lib.mkIf cfg.enable {
    services.nix-daemon.package = lib.mkDefault pkgs.lix;

    # Required for sandboxed builds with pasta to work
    boot.kernelModules = [ "tun" ];
    # covered by udev's default rules
    providers.devices.rules.nodes.tun = {
      match.kernel = "tun";
      mode = "0666";
      fallback = true;
    };
  };
}
