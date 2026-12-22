{
  lib,
  stdenv,
  fetchFromGitHub,

  meson,
  ninja,
  pkg-config,

  libcap,
  pam,
  audit,
  libselinux,

  # called by name by openrc's shell helpers, on the path set by RC_PATH_PREFIX below
  coreutils,
  gnugrep,

  # SELinux off explicitly, rather than meson's `auto`
  withSelinux ? false,

  # audit off: a dependency on machines without an audit subsystem
  withAudit ? false,

  # openrc's own `start-stop-daemon` and `supervise-daemon` authenticate with it when asked to
  # run something as another user
  withPam ? true,

  # the shell for service scripts: dash at /bin/sh, set up by activation
  shell ? "/bin/sh",

  # upstream uses `uucp`, which harmonix machines do not have
  lockGroup ? "root",

  # printed by `openrc --version` and by the boot banner
  branding ? null,
}:

stdenv.mkDerivation (finalAttrs: {
  pname = "openrc";
  version = "0.64";

  __structuredAttrs = true;
  strictDeps = true;

  src = fetchFromGitHub {
    owner = "OpenRC";
    repo = "openrc";
    tag = finalAttrs.version;
    hash = "sha256-qy/ldqLO9sXuPmUAiFW2QWdqPdnHY03OxFVkzkvn6/Q=";
  };

  nativeBuildInputs = [
    meson
    ninja
    pkg-config
  ];

  buildInputs = [
    # required on Linux
    libcap
  ]
  ++ lib.optional withPam pam
  ++ lib.optional withAudit audit
  ++ lib.optional withSelinux libselinux;

  mesonFlags = [
    (lib.mesonEnable "selinux" withSelinux)
    (lib.mesonEnable "audit" withAudit)
    (lib.mesonBool "pam" withPam)

    # openrc-init is PID 1 here, not sysvinit
    (lib.mesonBool "sysvinit" false)

    # network scripts, superseded by the ifupdown-ng and networkmanager modules
    (lib.mesonBool "newnet" false)

    (lib.mesonBool "bash-completions" false)
    (lib.mesonBool "zsh-completions" false)

    (lib.mesonOption "shell" shell)
    (lib.mesonOption "uucp_group" lockGroup)
    # absolute, or openrc resolves its configuration paths against the current directory
    "--sysconfdir=/etc"
  ]
  ++ lib.optional (branding != null) (lib.mesonOption "branding" branding);

  # meson installs runlevel symlinks by absolute path, outside $out; make them relative
  postPatch = ''
    substituteInPlace runlevels/meson.build \
      --replace-fail \
        "pointing_to: init_d_dir / service)" \
        "pointing_to: '../../init.d/' + service)" \
      --replace-fail \
        "pointing_to: init_d_dir / 'agetty.' + tty)" \
        "pointing_to: '../../init.d/agetty.' + tty)"

    # openrc-init resets PATH and execs `openrc` by name; there is no /sbin here
    substituteInPlace src/openrc-init/openrc-init.c \
      --replace-fail \
        '"/sbin:/usr/sbin:/bin:/usr/bin"' \
        '"${placeholder "out"}/bin:/sbin:/usr/sbin:/bin:/usr/bin"'

    # Services get RC_PATH_PREFIX as PATH (openrc filters PATH out), so it needs openrc's bin
    # and the tools its helpers call.
    substituteInPlace src/librc/rc.h.in \
      --replace-fail \
        'RC_LIBEXECDIR "/bin:/bin:/sbin:/usr/bin:/usr/sbin"' \
        'RC_LIBEXECDIR "/bin:${placeholder "out"}/bin:${coreutils}/bin:${gnugrep}/bin:/bin:/sbin:/usr/bin:/usr/sbin"'

    # absolute paths for the helpers' calls to openrc's own binaries
    substituteInPlace sh/supervise-daemon.sh \
      --replace-fail 'eval supervise-daemon "' 'eval ${placeholder "out"}/bin/supervise-daemon "' \
      --replace-fail '	supervise-daemon "' '	${placeholder "out"}/bin/supervise-daemon "'

    substituteInPlace sh/start-stop-daemon.sh \
      --replace-fail 'eval start-stop-daemon --start' 'eval ${placeholder "out"}/bin/start-stop-daemon --start' \
      --replace-fail '	start-stop-daemon --stop' '	${placeholder "out"}/bin/start-stop-daemon --stop'

    substituteInPlace sh/rc-functions.sh \
      --replace-fail 'rc-service --exists' '${placeholder "out"}/bin/rc-service --exists'

    substituteInPlace sh/functions.sh.in \
      --replace-fail 'rc-status --runlevel' '${placeholder "out"}/bin/rc-status --runlevel'

    substituteInPlace sh/init.sh.Linux.in \
      --replace-fail 'sys="$(openrc --sys)"' 'sys="$(${placeholder "out"}/bin/openrc --sys)"'

    substituteInPlace sh/openrc-user.sh.in \
      --replace-fail 'openrc --user boot' '${placeholder "out"}/bin/openrc --user boot' \
      --replace-fail 'exec openrc --user "' 'exec ${placeholder "out"}/bin/openrc --user "' \
      --replace-fail 'exec openrc --user shutdown' 'exec ${placeholder "out"}/bin/openrc --user shutdown'
  '';

  # meson would install the absolute sysconfdir literally, so the install is staged and moved.
  # $out/etc keeps openrc's stock scripts for reference; the module generates its own.
  preInstall = ''
    export DESTDIR="$NIX_BUILD_TOP/stage"
  '';

  postInstall = ''
    stage="$NIX_BUILD_TOP/stage"
    mkdir -p "$out"
    cp -a "$stage$out"/. "$out"/
    cp -a "$stage/etc" "$out/etc"
    rm -rf "$stage"
  '';

  meta = {
    description = "The OpenRC init system";
    homepage = "https://github.com/OpenRC/openrc";
    license = lib.licenses.bsd2;
    mainProgram = "openrc";
    platforms = lib.platforms.unix;
  };
})
