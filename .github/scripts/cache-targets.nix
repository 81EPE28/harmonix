# The tests one cache job builds the inputs of: shard `shard` of `of`, in `group`.
#
# - suite: every test but tests/modules (evaluation only) and tests/modules-boot, including the
#   no-initrd tests the pull request workflow leaves out.
# - modules-boot: every module booted on every implementation, split by module so no one
#   evaluation holds all of them.
{
  group,
  shard ? 0,
  of ? 1,
}:
let
  inherit (import (import ../../lon.nix).nixpkgs { }) lib;
  tests = import ../../tests { };

  children = value: lib.filter (name: name != "recurseForDerivations") (lib.attrNames value);

  # every test beneath `value`
  leaves =
    value:
    if lib.isDerivation value then
      [ value ]
    else if lib.isAttrs value then
      lib.concatMap (name: leaves value.${name}) (children value)
    else
      [ ];

  # every `of`th element, from the `shard`th
  mine = list: lib.concatLists (lib.imap0 (i: x: lib.optional (lib.mod i of == shard) x) list);

  suite = removeAttrs tests [
    "modules"
    "modules-boot"
  ];

  # each module's tests, one per implementation, kept together
  modules = lib.concatMap (
    kind: map (name: tests.modules-boot.${kind}.${name}) (children tests.modules-boot.${kind})
  ) (children tests.modules-boot);
in
if group == "suite" then
  mine (leaves suite)
else if group == "modules-boot" then
  lib.concatMap leaves (mine modules)
else
  throw "cache-targets: unknown group ${group}"
