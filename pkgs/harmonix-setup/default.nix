{
  lib,
  stdenv,
  finit,
  libite,
  libuev,
  kmod,
  util-linux,
  unixtools,

  # extraPackages can supply fsck.* helpers like e2fsprogs, dosfstools, etc ...
  extraPackages ? [ ],
}:
let
  # finit requires fsck, modprobe, mount & swap commands before PATH can be read from finit.conf
  PATH = lib.makeBinPath (
    [
      kmod
      unixtools.fsck
      util-linux.mount
      util-linux.swap
    ]
    ++ extraPackages
  );
in
stdenv.mkDerivation {
  pname = "harmonix-setup";
  version = "0.1.0";

  src = ./.;

  buildInputs = [
    finit
    libite
    libuev
  ];

  buildPhase = ''
    runHook preBuild

    # substitute the initial PATH for finit to use
    substituteInPlace harmonix-setup.c \
      --replace-fail '@initialPath@' "${PATH}"

    # compile the plugin as a shared library
    # flags based on finit-plugins build system
    $CC -shared -fPIC \
      -W -Wall -Wextra -Wno-unused-parameter -std=gnu99 \
      -D__FINIT__ \
      -I${finit.dev}/include \
      -o harmonix-setup.so \
      harmonix-setup.c

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall

    mkdir -p $out/lib/finit/plugins
    install -m 755 harmonix-setup.so $out/lib/finit/plugins/

    runHook postInstall
  '';

  meta = {
    description = "finit plugin for harmonix early boot initialization";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
  };
}
