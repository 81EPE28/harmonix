{
  lib,
  rustPlatform,
}:
# A minimal client for sessiond-backlight (session_backlight_v1): sets one device's brightness
# for the caller's active session, as brightnessctl does through logind. See src/main.rs.
rustPlatform.buildRustPackage {
  pname = "sessiond-brightness";
  version = "0.1.0";

  src = lib.cleanSource ./.;

  cargoLock.lockFile = ./Cargo.lock;

  meta = {
    description = "set a backlight or LED's brightness through sessiond-backlight";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
    mainProgram = "sessiond-brightness";
  };
}
