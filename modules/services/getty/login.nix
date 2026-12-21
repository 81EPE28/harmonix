# the command line of a login prompt on a terminal
#
# A function file, not a module: the VM's serial console uses it too.
{
  pkgs,
  lib,
}:
let
  # gettys default to /bin/login, which harmonix does not have
  loginProgram = "/run/current-system/sw/bin/login";

  agetty = pkgs.util-linux // {
    meta = pkgs.util-linux.meta // {
      mainProgram = "agetty";
    };
  };

  # how each getty is invoked, by name, so a configuration can say `args = "busybox"`. Each
  # takes the device, the login program, an optional autologin user and extra arguments, and
  # places them in its own syntax.
  args = {
    agetty =
      {
        device,
        login,
        autologin ? null,
        extraArgs ? [ ],
      }:
      [
        "--login-program"
        login
        "--noclear"
      ]
      # `--login-pause` waits for a keypress, so the boot output stays readable
      ++ lib.optionals (autologin != null) [
        "--autologin"
        autologin
        "--login-pause"
      ]
      ++ extraArgs
      ++ [
        device
        "linux"
      ];

    # `getty [OPTIONS] BAUD_RATE... TTY [TERMTYPE]`; `0` keeps the line's rate
    busybox =
      {
        device,
        login,
        autologin ? null,
        extraArgs ? [ ],
      }:
      if autologin != null then
        throw "services.getty: busybox getty has no autologin; use agetty for autologin on ${device}"
      else
        [
          "-l"
          login
        ]
        ++ extraArgs
        ++ [
          "0"
          device
          "linux"
        ];
  };

  # named apart because `commandFor` takes an `args` of its own, which shadows the set above
  agettyArgs = args.agetty;
in
{
  inherit args;

  # The device is the getty's own argument: it opens the terminal itself, so this command
  # works supervised or as an init's tty.
  commandFor =
    {
      package ? null,
      args ? null,
      extraArgs ? [ ],
      autologin ? null,
      device,
    }:
    let
      args' = if args != null then args else agettyArgs;
    in
    lib.concatStringsSep " " (
      [ (lib.getExe (if package != null then package else agetty)) ]
      ++ args' {
        inherit device extraArgs autologin;
        login = loginProgram;
      }
    );
}
