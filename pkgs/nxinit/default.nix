{
  lib,
  stdenv,
  fetchFromGitHub,

  hareHook,
  writableTmpDirAsHomeHook,

  # substituted into the source: nxinit has no config file or argv. The defaults (a shell, no
  # shutdown script) suit running it by hand.
  rcinit ? "/bin/sh",
  rcshutdown ? "/bin/false",
}:

# nxinit: like sinit, it runs one child, reaps, and answers reboot and poweroff signals.
# Pinned, as upstream is early and moving.
stdenv.mkDerivation (finalAttrs: {
  pname = "nxinit";
  version = "0.1.0-unstable-2026-10-04";

  src = fetchFromGitHub {
    owner = "bunless";
    repo = "nxinit";
    rev = "91afdfb7dfba1ad5c4a03b709489c3a8d9134eda";
    hash = "sha256-kDuFrR1fjYOZdhwBiJpDjMqqs4fjbf6bbdghVBZrz5c=";
  };

  # Takes rcinit and rcshutdown as constants. A shutdown signal spawns
  # `rcshutdown reboot|poweroff`, not waited on since it ends in reboot(2); the direct syscall
  # remains as a fallback if spawning fails. Also drops the 30-second reap alarm, which
  # `reap()`'s drain loop makes unnecessary.
  patches = [ ./init-and-shutdown-commands.patch ];

  postPatch = ''
    substituteInPlace src/nxinit.ha \
      --replace-fail '@rcinit@' ${lib.escapeShellArg rcinit} \
      --replace-fail '@rcshutdown@' ${lib.escapeShellArg rcshutdown}
  '';

  nativeBuildInputs = [
    hareHook
    writableTmpDirAsHomeHook
  ];

  buildPhase = ''
    runHook preBuild
    hare build -o nxinit ./src
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm755 nxinit "$out/bin/nxinit"
    runHook postInstall
  '';

  meta = {
    description = "A minimal init system for Linux";
    homepage = "https://github.com/bunless/nxinit";
    license = lib.licenses.mit;
    mainProgram = "nxinit";
    # hare builds for more than this, but the signal and reboot paths here are Linux-only
    # syscalls.
    platforms = lib.platforms.linux;
  };
})
