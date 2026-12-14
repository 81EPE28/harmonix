{ extendModules, lib, ... }:
let
  noClone = {
    specialisation = lib.mkOverride 0 { };
  };
in
{
  options.specialisation = lib.mkOption {
    type = lib.types.attrsOf (extendModules { modules = [ noClone ]; }).type;
    default = { };
    example = lib.literalExpression ''
      {
        nomodeset = {
          boot.kernelParams = [ "nomodeset" ];
        };
      }
    '';
    description = ''
      Additional configurations to build.
    '';
    visible = "shallow";
  };
}
