{
  lib,
  pkgsStatic,
}:
# Supervision for the thin backends (sinit, nxinit); see src/main.rs. Static, like harmonix-init:
# it runs as rc.init and needs no closure.
pkgsStatic.rustPlatform.buildRustPackage {
  pname = "harmonix-rc";
  version = "0.1.0";

  src = lib.cleanSource ./.;

  cargoLock.lockFile = ./Cargo.lock;

  # tested in VMs (tests/providers)
  doCheck = false;

  stripAllList = [ "bin" ];

  meta = {
    description = "jobs, ordering, shutdown and switch for an init which has none of them";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
    mainProgram = "harmonix-rc";
  };
}
