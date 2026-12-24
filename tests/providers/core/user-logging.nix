# each of a user's units logs to its own logger, as that user
#
# The same shape as the system's logging: `providers.services.users.<name>.log.command`, with `%n`
# set to the unit's name. A unit with `log = false` keeps its output to itself.
{
  pkgs,
  lib,
  backend,
  ...
}:
let
  coreLib = import ./lib.nix { inherit pkgs lib; };

  chatty =
    name:
    pkgs.writeShellScript name ''
      echo ${name}-says-hello
      ${lib.getExe' pkgs.coreutils "touch"} ${coreLib.markerDir}/${name}.ran
      exec ${lib.getExe' pkgs.coreutils "sleep"} infinity
    '';
in
{
  name = "providers.user-logging-${backend}";

  nodes.machine =
    { config, ... }:
    {
      imports = [ (import ./base.nix { inherit backend coreLib; }) ];

      # the service manager this row runs: harmonix-rc on the inits
      providers.services.user.backend = config.providers.services.backend;

      # systemd's session asks pid 1 to start the user's manager, which needs polkit's rule
      services.polkit.enable = backend == "systemd";

      environment.systemPackages = [ pkgs.procps ];

      users.users.alice = {
        group = "users";
        home = "/home/alice";
        uid = 3001;
      };

      providers.services.users.alice = {
        # writes into alice's home, which only alice can
        log.command = [
          "${pkgs.writeShellScript "alice-log" ''
            ${lib.getExe' pkgs.coreutils "mkdir"} -p /home/alice/log
            exec ${lib.getExe' pkgs.coreutils "cat"} >> /home/alice/log/"$1"
          ''}"
          "%n"
        ];

        units = {
          agent.type.service.command = chatty "agent";

          quiet = {
            type.service.command = chatty "quiet";
            log = false;
          };
        };
      };
    };

  testScript =
    { nodes, ... }:
    ''
      ${coreLib.prelude}

      machine.start()
      wait_booted()

      machine.succeed("install -d -o 3001 -g 100 -m 700 /home/alice")
      machine.wait_until_succeeds("test -d /run/user-services/alice || test -d /run/user/3001", timeout=90)

      machine.succeed(
          "setpriv --reuid=3001 --regid=100 --clear-groups "
          "${nodes.machine.config.providers.services.user.sessionLauncher} "
          "--user alice -- sleep infinity >/run/session-launch.log 2>&1 &"
      )

      with subtest("a user's unit logs to its own file"):
          machine.wait_until_succeeds("grep -q agent-says-hello /home/alice/log/agent", timeout=90)

      with subtest("written by the user"):
          machine.succeed("test \"$(stat -c %U /home/alice/log/agent)\" = alice")
          machine.fail("pgrep -u root -x cat")

      with subtest("a unit with log = false gets no logger"):
          machine.wait_until_succeeds("test -e ${coreLib.markerDir}/quiet.ran", timeout=90)
          machine.fail("test -e /home/alice/log/quiet")

      machine.shutdown()
    '';
}
