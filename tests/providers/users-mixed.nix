# two users, two user supervisors, one machine
#
# alice's tree runs under dinit and bob's under runit, chosen per user with
# `<backend>.userSupervisor.users`; no `providers.services.user.backend` is set. Each session
# starts its own user's supervisor, and ending it stops that supervisor with that backend's
# own stop signal: runit needs HUP, where TERM would leave bob's units running.
{
  name = "providers.users-mixed";

  nodes.machine =
    {
      pkgs,
      lib,
      ...
    }:
    let
      # identifiable by its argv once it has exec'd, unlike the session payload's sleep
      daemon =
        name: marker:
        pkgs.writeShellScript name ''
          export PATH=${lib.makeBinPath [ pkgs.coreutils ]}:$PATH
          mkdir -p /run/svc-test
          id -un > /run/svc-test/${name}.user
          exec sleep ${marker}
        '';
    in
    {
      imports = [ ../lib/contract-base.nix ];

      init.dinit.userSupervisor.users = [ "alice" ];
      init.runit.userSupervisor.users = [ "bob" ];

      environment.systemPackages = [ pkgs.procps ];

      users.users = {
        alice = {
          group = "users";
          home = "/home/alice";
          uid = 3001;
        };

        bob = {
          group = "users";
          home = "/home/bob";
          uid = 3002;
        };
      };

      providers.services.units.svc-test-dir = {
        type.oneshot.command = pkgs.writeShellScript "svc-test-dir" ''
          ${pkgs.coreutils}/bin/mkdir -p /run/svc-test
          ${pkgs.coreutils}/bin/chmod 1777 /run/svc-test
        '';
        requires = [ "tmpfiles-setup" ];
      };

      providers.services.users.alice.units.alice-agent.type.service.command =
        daemon "alice-agent" "100001";
      providers.services.users.bob.units.bob-agent.type.service.command = daemon "bob-agent" "100002";
    };

  testScript =
    { nodes, ... }:
    let
      launcher = nodes.machine.config.providers.services.user.sessionLauncher;
    in
    ''
      from datetime import timedelta

      machine.start()
      machine.wait_for_console_text("entering runlevel 2")

      with subtest("each user's tree is written for their own supervisor"):
          machine.succeed("test -e /etc/dinit-user/alice/alice-agent")
          machine.fail("test -e /etc/dinit-user/bob")

      machine.succeed("install -d -o 3001 -g 100 -m 700 /home/alice")
      machine.succeed("install -d -o 3002 -g 100 -m 700 /home/bob")

      machine.wait_until_succeeds("test -d /run/user-services/alice", timeout=90)
      machine.wait_until_succeeds("test -d /run/user-services/bob", timeout=90)

      with subtest("each session starts its user's supervisor"):
          for uid, user in [(3001, "alice"), (3002, "bob")]:
              machine.succeed(
                  f"setpriv --reuid={uid} --regid=100 --clear-groups "
                  f"${launcher} --user {user} -- sleep infinity >/run/session-{user}.log 2>&1 &"
              )

          machine.wait_until_succeeds("pgrep -u alice -x dinit", timeout=90)
          machine.wait_until_succeeds("pgrep -u bob -x runsvdir", timeout=90)
          machine.fail("pgrep -u alice -x runsvdir")
          machine.fail("pgrep -u bob -x dinit")

      with subtest("each user's units run, as that user"):
          for user in ["alice", "bob"]:
              machine.wait_until_succeeds(f"test -f /run/svc-test/{user}-agent.user", timeout=90)
              assert machine.succeed(f"cat /run/svc-test/{user}-agent.user").strip() == user

      with subtest("each user's tree is reported through its own implementation"):
          for user in ["alice", "bob"]:
              # `list`, not `status`: a user unit's `status` is the user's own tool's output, while
              # `list` gives every tree's units in the contract's states
              machine.wait_until_succeeds(
                  f"initctl list | grep -E '^{user} +{user}-agent +running$'", timeout=60
              )

      with subtest("ending bob's runit session stops his units; alice's are untouched"):
          machine.succeed("pkill -u bob -xf 'sleep infinity'")
          machine.wait_until_fails("pgrep -u bob -f 'sleep 100002'", timeout=timedelta(seconds=30))
          machine.wait_until_fails("pgrep -u bob -x runsvdir", timeout=timedelta(seconds=30))
          machine.succeed("pgrep -u alice -f 'sleep 100001'")

      with subtest("ending alice's dinit session stops hers"):
          machine.succeed("pkill -u alice -xf 'sleep infinity'")
          machine.wait_until_fails("pgrep -u alice -f 'sleep 100001'", timeout=timedelta(seconds=30))
          machine.wait_until_fails("pgrep -u alice -x dinit", timeout=timedelta(seconds=30))

      machine.shutdown()
    '';
}
