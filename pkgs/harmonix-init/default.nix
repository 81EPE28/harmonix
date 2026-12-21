{
  lib,
  pkgsStatic,
}:
# PID 1 on every boot path: harmonix-initrd in the initrd (src/bin/harmonix-initrd.rs), harmonix-init
# after it or without one (src/main.rs).
#
# Static: without an initrd it runs before anything is set up, and it needs no closure. musl,
# since nixpkgs has no static glibc.
pkgsStatic.rustPlatform.buildRustPackage {
  pname = "harmonix-init";
  version = "0.1.0";

  src = lib.cleanSource ./.;

  cargoLock.lockFile = ./Cargo.lock;

  # tested in VMs; PID 1 cannot run in the build sandbox
  doCheck = false;

  # `--strip-all`: 634k to 463k. Nothing reads the symbols, since panics abort.
  stripAllList = [ "bin" ];

  meta = {
    description = "harmonix PID 1 preamble: prepare /, activate the configuration, exec the service manager";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
    mainProgram = "harmonix-init";
  };
}
