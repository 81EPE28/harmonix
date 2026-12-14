# `system.build.vm`: this machine, bootable in qemu. The machine is evaluated again with
# vm-variant.nix on top, which replaces its disks and bootloader. Only evaluated when
# `system.build.vm` is asked for.
{
  config,
  extendModules,
  lib,
  ...
}:
let
  vmVariant = extendModules {
    modules = [
      ./vm-variant.nix

      {
        # the machine's own mounts, for the variant to replace (read from the outer evaluation)
        virtualisation.hostFileSystems = config.fileSystems;
      }
    ];
  };
in
{
  options.virtualisation.vmVariant = lib.mkOption {
    inherit (vmVariant) type;
    default = { };
    visible = "shallow";
    description = ''
      Configuration added only when the machine is built as a virtual machine, e.g. more memory
      or a stand-in for a disk:

      ```nix
      virtualisation.vmVariant = {
        virtualisation.memorySize = 8192;
        virtualisation.fileSystems."/persistent" = {
          device = "tmpfs";
          fsType = "tmpfs";
          neededForBoot = true;
        };
      };
      ```
    '';
  };

  config = {
    system.build.vm = lib.mkDefault config.virtualisation.vmVariant.system.build.vm;

    # a VM of a VM is refused here, rather than by infinite recursion
    virtualisation.vmVariant.options.virtualisation.vmVariant = lib.mkOption {
      apply = _: throw "virtualisation.vmVariant.virtualisation.vmVariant is not supported";
    };
  };

  # uses extendModules
  meta.buildDocsInSandbox = false;
}
