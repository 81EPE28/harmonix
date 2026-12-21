{
  lib,
  pkgs,
  kernelTarget,
  initrdTarget,
  topLevel,
  kernelParams,
}:
pkgs.writeText "limine.conf" ''
  timeout: 0

  /harmonix
  protocol: linux
  kernel_path: boot():${kernelTarget}
  cmdline: ${lib.concatStringsSep " " ([ "init=${topLevel}/init" ] ++ kernelParams)}
  module_path: boot():${initrdTarget}
''
