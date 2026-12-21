# finit's configuration files: finit.conf, and one file per stanza.
{ pkgs, lib }:
let
  format = import ./format.nix { inherit pkgs lib; } {
    sections = [
      "run"
      "service"
      "task"
    ];
  };

  keyValue = pkgs.formats.keyValue { };

  # `environment` and `path` go into an envfile. `reload-triggers` becomes a comment, so the
  # file changes with them and finit restarts the stanza.
  stanzaFile =
    section: name: stanza:
    let
      environment =
        stanza.environment or { }
        // lib.optionalAttrs (stanza.path or [ ] != [ ]) { PATH = lib.makeBinPath stanza.path; };
      triggers = stanza.reload-triggers or [ ];
    in
    format.generate "${name}.conf" (
      {
        ${section}.${name} =
          lib.removeAttrs stanza [
            "environment"
            "path"
            "priority"
            "reload-triggers"
          ]
          // lib.optionalAttrs (stanza ? conditions) { conditions = lib.unique stanza.conditions; }
          // lib.optionalAttrs (environment != { }) {
            envfile = toString (keyValue.generate "${name}.env" environment);
          };
      }
      // lib.optionalAttrs (triggers != [ ]) {
        "# reload-triggers" = lib.concatStringsSep ", " triggers;
      }
    );

  filesOf =
    section: fileName:
    lib.mapAttrs' (
      name: stanza: lib.nameValuePair (fileName name stanza) (stanzaFile section name stanza)
    );
in
{
  conf = format.generate "finit.conf";

  # Paths under /etc, mapped to their files. finit runs `run` stanzas in file name order, so
  # each one's `priority` leads its name.
  files =
    {
      services ? { },
      tasks ? { },
      run ? { },
    }:
    filesOf "service" (name: _: "finit.d/${name}.conf") services
    // filesOf "task" (name: _: "finit.d/${name}.conf") tasks
    // filesOf "run" (
      name: stanza: "finit.d/${lib.fixedWidthNumber 4 stanza.priority}-${name}.conf"
    ) run;
}
