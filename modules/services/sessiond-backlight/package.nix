# sessiond-backlight, from the same tree and vendored crates as nixpkgs' sessiond, which does not
# build it.
{
  lib,
  rustPlatform,
  sessiond,
}:
rustPlatform.buildRustPackage (finalAttrs: {
  __structuredAttrs = true;
  pname = "sessiond-backlight";
  inherit (sessiond) version src cargoDeps;

  cargoBuildFlags = [
    "--locked"
    "-p"
    "sessiond-backlight"
  ];
  cargoTestFlags = finalAttrs.cargoBuildFlags;

  meta = {
    description = "Backlight and LED brightness daemon for sessiond";
    inherit (sessiond.meta) homepage license platforms;
    mainProgram = "sessiond-backlight";
  };
})
