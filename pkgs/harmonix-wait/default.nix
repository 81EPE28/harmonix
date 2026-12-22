{
  lib,
  pkgsStatic,
}:
# The `waitFor` readiness kinds, as one binary; see src/main.rs. Static, like harmonix-init: it
# runs in early units.
pkgsStatic.rustPlatform.buildRustPackage {
  pname = "harmonix-wait";
  version = "0.1.0";

  src = lib.cleanSource ./.;

  cargoLock.lockFile = ./Cargo.lock;

  # no dependencies to resolve, so the lock has one entry and nothing to vendor.
  doCheck = false;

  stripAllList = [ "bin" ];

  meta = {
    description = "block until a path, socket or pidfile says its unit is live";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
    mainProgram = "harmonix-wait";
  };
}
