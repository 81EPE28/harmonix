{
  lib,
  pkgsStatic,
}:
# The last step of a minimal PID 1's shutdown; see src/main.rs. Static, like harmonix-init: it runs
# after the service manager has stopped.
pkgsStatic.rustPlatform.buildRustPackage {
  pname = "harmonix-power";
  version = "0.1.0";

  src = lib.cleanSource ./.;

  cargoLock.lockFile = ./Cargo.lock;

  # tested in VMs (tests/providers)
  doCheck = false;

  stripAllList = [ "bin" ];

  meta = {
    description = "sync, then reboot, power off or halt";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
    mainProgram = "harmonix-power";
  };
}
