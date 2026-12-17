{
  lib,
  stdenv,
  fetchurl,
}:
stdenv.mkDerivation (finalAttrs: {
  pname = "perp";
  version = "2.07";

  src = fetchurl {
    url = "http://b0llix.net/perp/distfiles/perp-${finalAttrs.version}.tar.gz";
    hash = "sha256-EiL+McFgFNiyp4QW+Tup+MMe3bw4GtyQIfpdl2RHWBU=";
  };

  # sissylog: fall back to the console when syslog is not up yet
  patches = [ ./sissylog-cons.patch ];

  # PERP_MAX: services per perpd (upstream default 200). The rest lets 2013-era C build with a
  # current compiler.
  env.NIX_CFLAGS_COMPILE = toString [
    "-DPERP_MAX=1000"
    "-std=gnu17"
    "-Wno-error=incompatible-pointer-types"
    "-Wno-error=implicit-function-declaration"
    "-Wno-error=int-conversion"
  ];

  makeFlags = [
    "CC=${stdenv.cc.targetPrefix}cc"
    "BINDIR=${placeholder "out"}/bin"
    "SBINDIR=${placeholder "out"}/bin"
    "MANDIR=${placeholder "out"}/share/man"
  ];

  meta = {
    description = "Persistent process supervision";
    homepage = "http://b0llix.net/perp/";
    license = lib.licenses.free;
    platforms = lib.platforms.unix;
    mainProgram = "perpd";
  };
})
