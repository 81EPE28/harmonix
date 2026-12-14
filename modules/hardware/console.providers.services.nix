# How the console is set up, as providers.services units.
{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.hardware.console;

  # the font and colour commands
  fontEnv = pkgs.buildEnv {
    name = "console-fonts";
    paths = [ pkgs.kbd ] ++ cfg.packages;
    pathsToLink = [
      "/share/consolefonts"
      "/share/kbd/consolefonts"
    ];
  };

  setfontCmd =
    if cfg.font == null then
      null
    else
      let
        fontArg = lib.escapeShellArg cfg.font;
        mapArg = lib.optionalString (
          cfg.keyMap != null
        ) " -m ${fontEnv}/share/consolefonts/${lib.escapeShellArg cfg.keyMap}.acm 2>/dev/null || true";
      in
      "${pkgs.kbd}/bin/setfont ${fontArg} -C /dev/console || ${pkgs.kbd}/bin/setfont ${fontEnv}/share/consolefonts/${fontArg} -C /dev/console${mapArg}";

  colorsScript = lib.optionalString (cfg.colors != [ ]) (
    let
      inherit (lib) imap0 concatStringsSep;
      esc = "\033]P";
      entries = imap0 (i: c: "${esc}${lib.toHexString i}${c}") cfg.colors;
    in
    ''printf "${concatStringsSep "" entries}" > /dev/console''
  );
in
{
  config = lib.mkIf cfg.enable {
    providers.services.units.loadkmap = {
      description = "load console keymap";

      # no requires: /dev/console is on devtmpfs, mounted before any unit runs
      requires = [ ];

      # not fatal: a keymap the console rejects is reported, not a reason to stop booting
      type.oneshot.command = pkgs.writeShellScript "loadkmap" ''
        ${pkgs.busybox}/bin/loadkmap < ${cfg.binaryKeyMap} ||
          echo "loadkmap: could not load the console keymap; continuing" >&2
      '';
    };

    providers.services.units.setvesablank =
      let
        value = if cfg.setvesablank then "on" else "off";
      in
      {
        description = "turn vesa screen blanking ${value}";

        # after the logger, where there is one
        requires = config.providers.services.lib.present [ "syslogd" ];

        # not fatal: many consoles have no VESA blanking
        type.oneshot.command = pkgs.writeShellScript "setvesablank" ''
          ${pkgs.kbd}/bin/setvesablank ${value} ||
            echo "setvesablank: this console does not support blanking; continuing" >&2
        '';
      };

    providers.services.units.console-setup = lib.mkIf (cfg.font != null || cfg.colors != [ ]) {
      description = "set console font and colors";

      # after the logger, where there is one
      requires = config.providers.services.lib.present [ "syslogd" ];

      # not fatal: a font the console rejects is reported, not a reason to stop booting
      type.oneshot.command = pkgs.writeShellScript "console-setup" ''
        ${lib.optionalString (cfg.font != null) setfontCmd}
        ${colorsScript}
        exit 0
      '';
    };
  };
}
