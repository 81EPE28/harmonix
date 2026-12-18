# Per-user service trees, and how a login session starts one.
#
# Each user's units run under that user's own supervisor. The session starts it and stops it,
# so the units inherit the session's environment.
{
  config,
  options,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.providers.services;

  # a user's logger from providers.logging, or null
  userLogger = config.providers.logging.lib.userCommand;

  # Requires that leave a user's tree. The user's supervisor cannot see system units.
  crossTree = lib.concatLists (
    lib.mapAttrsToList (
      user: u:
      lib.concatLists (
        lib.mapAttrsToList (
          name: unit:
          map (dep: "providers.services.users.${user}.units.${name} -> ${dep}") (
            lib.filter (dep: !(u.units ? ${dep})) unit.requires
          )
        ) u.units
      )
    ) cfg.users
  );

  # The launcher (pkgs/finix-session-launch) reads its configuration from
  # /etc/finix/session-launch, one value per file:
  #
  #   stop-signal              signal that stops a supervisor; see `supervisor.stopSignal`
  #   kill                     coreutils' kill, used to send it
  #   bus                      the session bus daemon, when dbus is enabled
  #   users/<name>/supervisor  `supervisor.command` for that user
  #   users/<name>/stop        `supervisor.stop`, if the implementation has one
  #   users/<name>/variables   the user's `sessionVariables`, one NAME=VALUE per line
  launcherPackage = pkgs.callPackage ../../../pkgs/finix-session-launch { };

  hasSupervisor = cfg.user.manager ? supervisor;

  # One NAME=VALUE per line. The launcher expands variable references, not commands.
  variablesFile =
    vars:
    pkgs.writeText "session-variables" (
      lib.concatStringsSep "\n" (lib.mapAttrsToList (name: value: "${name}=${value}") vars)
    );

  # One argument per line, unquoted. An argument cannot contain a newline.
  argvFile = name: argv: pkgs.writeText name (lib.concatStringsSep "\n" argv);

  launcherConfig = pkgs.runCommandLocal "session-launch-config" { } (
    ''
      mkdir -p $out/users
      printf '%s' ${
        lib.escapeShellArg (if hasSupervisor then cfg.user.manager.supervisor.stopSignal else "TERM")
      } > $out/stop-signal
      printf '%s' ${lib.getExe' pkgs.coreutils "kill"} > $out/kill
    ''
    # The session bus. The launcher adds the remaining flags.
    + lib.optionalString config.services.dbus.enable ''
      cp ${
        argvFile "session-bus" [
          "${config.services.dbus.package}/bin/dbus-daemon"
          "--session"
        ]
      } $out/bus
    ''
    + lib.concatMapStrings (
      user:
      let
        u = cfg.users.${user};
      in
      ''
        mkdir -p $out/users/${user}
      ''
      + lib.optionalString hasSupervisor ''
        cp ${argvFile "supervisor-${user}" (cfg.user.manager.supervisor.command user)} $out/users/${user}/supervisor
      ''
      + lib.optionalString (hasSupervisor && cfg.user.manager.supervisor.stop != null) ''
        cp ${argvFile "supervisor-stop-${user}" (cfg.user.manager.supervisor.stop user)} $out/users/${user}/stop
      ''
      + lib.optionalString (u.sessionVariables != { }) ''
        cp ${variablesFile u.sessionVariables} $out/users/${user}/variables
      ''
      + lib.optionalString (u.log.command != null) ''
        cp ${argvFile "log-${user}" u.log.command} $out/users/${user}/log
      ''
    ) (lib.attrNames cfg.users)
  );

  # A bare executable path, so it can be used directly as a command.
  launcher = pkgs.runCommandLocal "session-launch" { } ''
    ln -s ${lib.getExe launcherPackage} $out
  '';

  # Finds the compositor's `wayland-N` socket. Compositors pick the first free N, so it is
  # looked up, and its absence means the compositor is not ready. `*.*` skips the lock files.
  # Takes the lowest N, which is wrong if the user has two graphical sessions.
  waylandSessionEnv = pkgs.writeShellScript "wayland-session-env" ''
    [ -n "''${XDG_RUNTIME_DIR:-}" ] || exit 1

    socket=$(
      cd "$XDG_RUNTIME_DIR" 2>/dev/null &&
        ${lib.getExe pkgs.findutils} . -maxdepth 1 -name 'wayland-*' -not -name '*.*' \
          -printf '%f\n' | ${lib.getExe' pkgs.coreutils "sort"} | ${lib.getExe' pkgs.coreutils "head"} -1
    )

    [ -n "$socket" ] || exit 1

    echo "WAYLAND_DISPLAY=$socket"
  '';

  # A session entry's `Exec=`: through the launcher when user trees exist, otherwise
  # `dbus-run-session`.
  sessionCommand =
    {
      payload,
      sessionEnv ? null,
      log ? null,
    }:
    if cfg.users != { } then
      lib.escapeShellArgs (
        [ "${launcher}" ]
        ++ lib.optionals (log != null) [
          "--log"
          log
        ]
        ++ lib.optionals (sessionEnv != null) [
          "--session-env"
          "${sessionEnv}"
        ]
        ++ [ "--" ]
        ++ payload
      )
    else
      lib.escapeShellArgs (
        [
          "${pkgs.dbus}/bin/dbus-run-session"
          "--"
        ]
        ++ payload
      );
in
{
  options.providers.services = {
    user.backend = lib.mkOption {
      # `backend`'s enum, so only imported implementations can be named
      type = lib.types.nullOr options.providers.services.backend.type;
      default = null;
      description = ''
        The implementation supervising per-user units, or null for none. Each user's session
        starts its own instance.

        It may differ from {option}`providers.services.backend`. It must be an implementation
        that can run as a user.
      '';
    };

    user.manager = lib.mkOption {
      internal = true;
      default = {
        none = { };
      };
      description = ''
        What the implementation named by {option}`providers.services.user.backend` can do for
        the user scope. Set by that implementation, not by a machine.
      '';
      type = lib.types.attrTag {
        none = lib.mkOption {
          description = ''
            This implementation cannot supervise a user's tree. The default.
          '';
          type = lib.types.submodule { };
        };

        supervisor = lib.mkOption {
          description = ''
            This implementation has a per-user mode and can be one user's own supervisor.
          '';
          type = lib.types.submodule {
            options.command = lib.mkOption {
              type = lib.types.functionTo (lib.types.listOf lib.types.str);
              description = ''
                Given a username, the argv of that user's supervisor. Executed directly, without
                a shell.

                Run by {option}`providers.services.user.sessionLauncher` as the user, inside the
                session. It must stay in the foreground.
              '';
            };

            options.stopSignal = lib.mkOption {
              type = lib.types.str;
              default = "TERM";
              example = "HUP";
              description = ''
                Signal the launcher sends the supervisor when the session ends. runit needs
                `HUP`: on `TERM`, `runsvdir` exits and leaves its services running.

                The launcher sends SIGKILL if the process is still running five seconds later.
              '';
            };

            options.stop = lib.mkOption {
              type = with lib.types; nullOr (functionTo (listOf str));
              default = null;
              description = ''
                Given a username, a command that stops that user's supervisor. Run as the user
                when the session ends, instead of sending {option}`stopSignal`.

                Needed when the launcher's child is not the supervisor itself, as with systemd.
                The launcher still sends SIGKILL to its child after five seconds.
              '';
            };
          };
        };
      };
    };

    user.sessionLauncher = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      default = launcher;
      defaultText = lib.literalMD "a generated binary";
      description = ''
        What a login session runs instead of running its payload directly:

        ```
        sessionLauncher [--user <name>] [--session-env <program>] [--log <name>] -- <payload> [args...]
        ```

        In order, it:

        1. starts a session bus, if {option}`services.dbus.enable` is set and there is none;
        2. starts the payload;
        3. runs `--session-env` until it succeeds, and exports the `NAME=VALUE` lines it prints;
        4. starts the user's supervisor;
        5. when the payload exits, stops the supervisor, then the bus.

        The exit status is the payload's.

        - `--user` defaults to the user the launcher runs as.
        - `--log` pipes the payload's, supervisor's and bus's output to the user's
          {option}`providers.services.users.<name>.log.command`, with `%n` set to that name.
          Without one, output is left where it was.
        - `--session-env` is a program run with no arguments, e.g.
          {option}`providers.services.user.waylandSessionEnv`.
      '';
    };

    user.sessionCommand = lib.mkOption {
      type = with lib.types; functionTo str;
      readOnly = true;
      default = sessionCommand;
      defaultText = lib.literalMD "a function building a session entry's `Exec=`";
      description = ''
        Builds the `Exec=` line for a session entry (a `.desktop` file in
        `share/wayland-sessions` or `share/xsessions`):

        ```nix
        Exec=''${config.providers.services.user.sessionCommand {
          payload = [ (lib.getExe cfg.package) ];
          sessionEnv = config.providers.services.user.waylandSessionEnv;
          log = "sway";
        }}
        ```

        `payload` is an argv. `sessionEnv` and `log` map to the launcher's `--session-env` and
        `--log`, and are omitted when null.

        With {option}`providers.services.users` set, the payload runs under the session
        launcher. Otherwise it runs under `dbus-run-session`, and `sessionEnv` and `log` are
        ignored.

        X sessions need no `sessionEnv`: the display manager sets `DISPLAY` beforehand.
      '';
    };

    user.waylandSessionEnv = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      default = waylandSessionEnv;
      defaultText = lib.literalMD "a generated script";
      description = ''
        A `--session-env` for Wayland compositors. It succeeds once a `wayland-N` socket exists
        in `$XDG_RUNTIME_DIR`, and prints `WAYLAND_DISPLAY`.

        It takes the lowest-numbered socket, so it is only correct while the user has one
        graphical session.
      '';
    };

    users = lib.mkOption {
      default = { };
      description = ''
        Per-user service trees. They start and stop with the user's session.

        A user's units may only require units in the same tree. The user's supervisor cannot
        see system units.

        For a system unit that runs as a user, use {option}`providers.services.units` with
        `user` set.
      '';
      type = lib.types.attrsOf (
        lib.types.submodule (
          { name, config, ... }:
          {
            # Without systemd's user manager, home-manager's environment.d variables are never
            # read. This sets them for the whole session, e.g. so `QT_QPA_PLATFORMTHEME` reaches
            # apps the compositor starts.
            options.sessionVariables = lib.mkOption {
              # accepts home-manager's int and path values, e.g. XCURSOR_SIZE = 32
              type = lib.types.attrsOf (
                lib.types.coercedTo lib.types.int builtins.toString (
                  lib.types.coercedTo lib.types.path builtins.toString lib.types.str
                )
              );
              default = { };
              example = {
                QT_QPA_PLATFORMTHEME = "qt5ct";
              };
              description = ''
                Environment variables for this user's whole session: the payload, the supervisor,
                and everything they start. Set before the payload starts.

                Values may reference other variables, as in `environment.d(5)`: `$NAME`,
                `''${NAME}`, `''${NAME:+text}` and `''${NAME:-text}`. Nothing else is expanded.
                Command substitutions are not run.
              '';
            };

            options.units = lib.mkOption {
              inherit (options.providers.services.units) type;
              default = { };
              description = ''
                This user's units. See {option}`providers.services.units`.
              '';
            };

            options.log.command = lib.mkOption {
              type = with lib.types; nullOr (listOf str);
              default = userLogger name;
              defaultText = lib.literalMD ''
                this user's logger from {option}`providers.logging`, or `null` when it has none
              '';
              example = [
                "s6-log"
                "T"
                "/home/alice/.local/state/log/%n"
              ];
              description = ''
                The program this user's output is piped to, as an argv, run as this user. It
                reads stdout and stderr, merged, on its standard input.

                Each of the user's units gets its own, with `%n` replaced with the unit's name. A
                unit opts out with its `log`. A session started with `--log` gets one too, with
                `%n` replaced with that name, for the payload's, the supervisor's and the session
                bus's output.

                `null` leaves output where it was: the user's supervisor's, and the session's in
                the display manager's log.
              '';
            };

            options.log.commands = lib.mkOption {
              type = with lib.types; attrsOf (nullOr (listOf str));
              readOnly = true;
              internal = true;
              default = lib.mapAttrs (
                name: unit:
                if unit.log && config.log.command != null then
                  map (lib.replaceStrings [ "%n" ] [ name ]) config.log.command
                else
                  null
              ) config.units;
              description = "Each of this user's units' logger argv, or null. For implementations.";
            };
          }
        )
      );
    };
  };

  config = {
    environment.etc = lib.mkIf (cfg.users != { }) {
      "finix/session-launch".source = launcherConfig;
    };

    # command substitutions in session variables are kept as literal text
    warnings = lib.concatLists (
      lib.mapAttrsToList (
        user: u:
        lib.mapAttrsToList
          (
            name: _:
            "providers.services.users.${user}.sessionVariables.${name} contains a command"
            + " substitution, which the session launcher does not evaluate - there is no shell in"
            + " it. The value is used as written. Compute it in Nix instead."
          )
          (
            lib.filterAttrs (
              _: value: lib.hasInfix "$(" (toString value) || lib.hasInfix "`" (toString value)
            ) u.sessionVariables
          )
      ) cfg.users
    );

    assertions = [
      {
        assertion = cfg.users != { } -> cfg.user.manager ? supervisor;
        message =
          if cfg.user.backend == null then
            ''
              providers.services.users declares a tree for ${lib.concatStringsSep ", " (lib.attrNames cfg.users)}, but providers.services.user.backend is not set, so there is nothing to
              supervise them.

              Set providers.services.user.backend, or use providers.services.units with `user`
              to run system units as a user.
            ''
          else
            ''
              providers.services.user.backend is ${cfg.user.backend}, which cannot run as a
              user, so it cannot supervise the tree declared for ${lib.concatStringsSep ", " (lib.attrNames cfg.users)}.

              Name an implementation with a per-user mode (finit has none), or use
              providers.services.units with `user` to run system units as a user.
            '';
      }

      {
        assertion = crossTree == [ ];
        message = ''
          These requires name units outside the user's tree, which the user's supervisor cannot
          see:
          ${lib.concatStringsSep "\n" crossTree}

          Require units in the same tree only. Anything the tree needs from the system must be
          running before the session starts.
        '';
      }

      # nothing would run a shutdown unit in a user's tree
      (
        let
          steps = lib.concatLists (
            lib.mapAttrsToList (
              user: u:
              map (name: "providers.services.users.${user}.units.${name}") (
                lib.attrNames (lib.filterAttrs (_: unit: unit.type ? shutdown) u.units)
              )
            ) cfg.users
          );
        in
        {
          assertion = steps == [ ];
          message = ''
            A user's tree cannot hold shutdown units:
            ${lib.concatStringsSep "\n" steps}
          '';
        }
      )
    ];
  };
}
