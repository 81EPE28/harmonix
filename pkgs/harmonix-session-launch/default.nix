{
  lib,
  pkgsStatic,
}:
# Runs a login session; see src/main.rs. Static, like harmonix-init, so it needs no interpreter.
# Reads /etc/harmonix/session-launch, written by `providers.services.user.sessionLauncher`.
pkgsStatic.rustPlatform.buildRustPackage {
  pname = "harmonix-session-launch";
  version = "0.1.0";

  src = lib.cleanSource ./.;

  cargoLock.lockFile = ./Cargo.lock;

  # no dependencies to resolve, so the lock has one entry and nothing to vendor.
  doCheck = false;

  stripAllList = [ "bin" ];

  meta = {
    description = "start a session's payload and the service tree beside it";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
    mainProgram = "harmonix-session-launch";
  };
}
