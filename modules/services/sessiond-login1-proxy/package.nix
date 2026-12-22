{
  lib,
  rustPlatform,
  fetchgit,
}:
rustPlatform.buildRustPackage (finalAttrs: {
  __structuredAttrs = true;
  pname = "sessiond-login1-proxy";
  version = "0.1.0-unstable-2026-10-20";

  src = fetchgit {
    url = "https://tangled.org/r0chd.pl/sessiond-login1-proxy";
    rev = "ab7c877723cfc25a8baeb4ebd5a0d39c0b6b895e";
    hash = "sha256-jO9CehmUWOpDKo0h5Z1OfO1LSfXn1092Ih5j8LWSCZs=";
  };

  cargoHash = "sha256-NHSQMCS3692u1d3DNGYWJ3Q6w9Em+BMlW96yGT6OdXI=";

  # It looks for sessiond-backlight at /run/sessiond-backlight.sock; sessiond-backlight listens at
  # /run/sessiond/backlight.sock (0.3.0 through current main), so SetBrightness never reaches it.
  postPatch = ''
    substituteInPlace src/main.rs \
      --replace-fail '"/run/sessiond-backlight.sock"' '"/run/sessiond/backlight.sock"'
  '';

  postInstall = ''
    install -Dm644 dbus/org.freedesktop.login1.conf \
      $out/share/dbus-1/system.d/org.freedesktop.login1.conf
  '';

  meta = {
    description = "A login1-compatible service for sessiond";
    homepage = "https://tangled.org/r0chd.pl/sessiond-login1-proxy";
    license = lib.licenses.gpl3Only;
    platforms = lib.platforms.linux;
    mainProgram = "sessiond-login1-proxy";
  };
})
