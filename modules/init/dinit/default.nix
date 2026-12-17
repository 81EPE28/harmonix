{
  pkgs,
  lib,
  ...
}:
{
  imports = [ ./providers.services.nix ];

  options.dinit.package = lib.mkOption {
    type = lib.types.package;
    default = pkgs.dinit;
    defaultText = lib.literalExpression "pkgs.dinit";
    description = ''
      The dinit package to use.
    '';
  };
}
