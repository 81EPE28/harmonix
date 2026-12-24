# A switch that restarts a unit leaves the units requiring it running.
#
# `upstream` changes between the generations, so the switch restarts it. `downstream` requires it
# and is unchanged: it must be running afterwards, and keep its pid except on s6-rc, which restarts
# dependants with what they require.
{
  pkgs,
  lib,
  testLib,
  backend,
  ...
}:
let
  coreLib = import ./lib.nix { inherit pkgs lib; };

  # `<manager>-on-<init>` rows run that manager
  manager = lib.head (lib.splitString "-on-" backend);

  base = {
    imports = [ (import ./base.nix { inherit backend coreLib; }) ];

    providers.services.units = {
      upstream = {
        type.service.command = coreLib.daemon "upstream";
        requires = [ "tmpfiles-setup" ];
      };

      downstream = {
        type.service.command = coreLib.daemon "downstream";
        requires = [
          "tmpfiles-setup"
          "upstream"
        ];
      };
    };
  };

  # only `upstream` differs
  next = {
    imports = [ base ];
    providers.services.units.upstream.environment.GENERATION = "2";
  };

  nextSystem = (testLib.evalNode "machine" next).config.system.topLevel;
in
{
  name = "providers.switch-dependants-${backend}";

  nodes.machine = base;

  testScript = ''
    ${coreLib.prelude}

    machine.start()
    wait_booted()

    with subtest("both are up"):
        machine.wait_until_succeeds("pgrep -f '[h]armonix-daemon-upstream'", timeout=60)
        machine.wait_until_succeeds("pgrep -f '[h]armonix-daemon-downstream'", timeout=60)
        upstream_before = pid_of("upstream")
        downstream_before = pid_of("downstream")

    with subtest("switching restarts upstream"):
        out = machine.succeed(
            "set -o pipefail; ${nextSystem}/bin/switch-to-configuration test 2>&1 | tee /dev/console"
        )
        print(out)
        machine.wait_until_succeeds("pgrep -f '[h]armonix-daemon-upstream'", timeout=60)
        assert pid_of("upstream") != upstream_before, "upstream was not restarted"

    with subtest("downstream is running"):
        machine.wait_until_succeeds("pgrep -f '[h]armonix-daemon-downstream'", timeout=60)
        downstream_after = pid_of("downstream")
        if ${if manager == "s6-rc" then "False" else "True"}:
            assert downstream_after == downstream_before, (
                f"downstream was restarted: {downstream_before} -> {downstream_after}"
            )

    machine.shutdown()
  '';
}
