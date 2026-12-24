# the machine a core test runs on, once per implementation
#
# The only thing that differs between the four instantiations is the name in
# `providers.services.backend` and the module that name refers to. Everything else is identical,
# which is what makes a difference in the result attributable to the implementation rather than
# to the configuration.
{
  backend,
  coreLib,
}:
{
  config,
  lib,
  modules,
  ...
}:
let
  inits = [
    "sinit"
    "nxinit"
    "runit-init"
    "s6-linux-init"
  ];

  # `<manager>-on-<init>` runs that service manager under that init
  parts = lib.splitString "-on-" backend;
  hosted = lib.length parts == 2;
  manager = lib.head parts;

  # perp has no PID 1 of its own; sinit hosts it
  init =
    if hosted then
      lib.last parts
    else if backend == "perp" then
      "sinit"
    else
      backend;
in
{
  # finit is in the default module set; the others are opted into by name
  imports =
    lib.optional (manager != "finit") modules.${manager}
    ++ lib.optional (init != manager) modules.${init};

  # An init's `enable` also selects harmonix-rc, unless the service manager is named.
  init.${init}.enable = lib.mkIf (lib.elem init inits) true;
  providers.services.backend = lib.mkIf (!lib.elem backend inits) manager;

  # a device manager, which every one of these needs and none of them has to describe: the
  # module emits contract units, so this is the same daemon on all four.
  services.mdevd.enable = true;

  # one login prompt, on tty1, said once for every backend.
  #
  # Attached to nothing: nothing in these tests is waiting for the system to be up before a
  # prompt is useful, and a test which stalls the boot is one where a prompt is the only way
  # to see why.
  services.getty = {
    enable = true;
    ttys = [ "tty1" ];
  };
  providers.services.units.tty-tty1.requires = [ ];

  # the marker directory, made once before any unit runs rather than by each unit for itself.
  # 1777 because a unit running as somebody else writes here too, and `mkdir -p` from whichever
  # unit happened to be first would leave it owned by root and unwritable by them - which looks
  # exactly like the unit never having started.
  providers.services.tmpfiles.rules = [
    {
      path = coreLib.markerDir;
      type.directory.mode = "1777";
    }
  ];

  providers.services.units.booted = coreLib.bootedUnit config.providers.services.units;
}
