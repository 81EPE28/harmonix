# The unit graph as a Mermaid flowchart: system.build.serviceGraph.
#
# Draws `providers.services.units` as configured. Units a backend adds internally are not shown.
{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.providers.services;

  enabled = lib.filterAttrs (_: u: u.enable) cfg.units;

  kindOf = unit: lib.head (lib.attrNames unit.type);
  variantOf = unit: unit.type.${kindOf unit};

  # the readiness kind the unit resolved to
  tagOf =
    r:
    let
      k = if lib.isString r then r else lib.head (lib.attrNames r);
    in
    if k == "waitFor" && !(lib.isString r) then "waitFor.${lib.head (lib.attrNames r.waitFor)}" else k;

  readinessOf =
    unit:
    let
      v = variantOf unit;
    in
    if !(v ? readiness) then
      null
    else if lib.isList v.readiness then
      (if v.readiness == [ ] then null else tagOf (lib.head v.readiness))
    else
      tagOf v.readiness;

  # Mermaid ids must be bare words. The prefix avoids keywords like `end`.
  idOf =
    prefix: name:
    prefix + lib.stringAsChars (c: if builtins.match "[A-Za-z0-9_]" c != null then c else "_") name;

  unitId = idOf "u_";

  # Units that require nothing start at boot. They hang off `start`, which makes a missing
  # dependency easy to spot.
  isRoot = unit: unit.requires == [ ] && kindOf unit != "shutdown";

  # a shutdown unit which requires no other shutdown unit, and so runs first on the way down
  isFirstDown = unit: kindOf unit == "shutdown" && unit.requires == [ ];

  # Drawing-only nodes for where boot and shutdown begin. Their edges are dotted.
  startId = "g_start";
  stopId = "g_stop";

  # Rounded: service. Square: oneshot. Trapezoid: shutdown.
  shapeFor =
    kind: id: label:
    if kind == "service" then
      "${id}(${label}):::service"
    else if kind == "oneshot" then
      "${id}[${label}]:::oneshot"
    else
      "${id}[/${label}\\]:::shutdown";

  nodeFor =
    name: unit:
    let
      readiness = readinessOf unit;

      # second line: the kind, and the readiness for services
      note = if readiness != null then " · ${readiness}" else "";
      label = ''"${name}<br/>${kindOf unit}${note}"'';
    in
    shapeFor (kindOf unit) (unitId name) label;

  # The transitive reduction of `requires`, as { from, to } pairs: an edge is dropped when a
  # longer path already implies it. `ancestors` is an attrset, so each is computed once.
  reducedEdges =
    units:
    let
      depsOf = name: lib.unique (lib.filter (dep: units ? ${dep}) units.${name}.requires);
      ancestors = lib.mapAttrs (
        name: _: lib.unique (lib.concatMap (dep: [ dep ] ++ ancestors.${dep}) (depsOf name))
      ) units;
      implied = name: dep: lib.any (other: other != dep && lib.elem dep ancestors.${other}) (depsOf name);
    in
    lib.concatLists (
      lib.mapAttrsToList (
        name: _:
        map (dep: {
          from = dep;
          to = name;
        }) (lib.filter (dep: !(implied name dep)) (depsOf name))
      ) units
    );

  roots = lib.attrNames (lib.filterAttrs (_: isRoot) enabled);
  firstDown = lib.attrNames (lib.filterAttrs (_: isFirstDown) enabled);

  # A user's tree as a separate subgraph, with no edges to the system's. Ids are prefixed per
  # user, since two users may have units with the same name.
  userTree =
    user: u:
    let
      units = lib.filterAttrs (_: v: v.enable) u.units;
      prefix = idOf "s_" user + "_";
      nid = idOf prefix;

      # the tree's entry point. `g_` keeps it apart from a unit named `session`.
      sessionId = "${prefix}g_session";
      treeRoots = lib.attrNames (lib.filterAttrs (_: isRoot) units);
    in
    [
      "  subgraph ${prefix}tree[\"${user} · ${toString (lib.length (lib.attrNames units))} units\"]"
      "    direction LR"
      "    ${sessionId}((session)):::entry"
    ]
    ++ lib.mapAttrsToList (
      name: unit: "    ${shapeFor (kindOf unit) (nid name) ''"${name}<br/>${kindOf unit}"''}"
    ) units
    ++ map (r: "    ${sessionId} -.-> ${nid r}") treeRoots
    ++ map (e: "    ${nid e.from} --> ${nid e.to}") (reducedEdges units)
    ++ [ "  end" ];

  mermaid = lib.concatStringsSep "\n" (
    [
      "---"
      "title: ${
        config.networking.hostName or "harmonix"
      } · ${cfg.backend} · ${toString (lib.length (lib.attrNames enabled))} units"
      "---"

      "flowchart LR"
      "  %% rounded: service. square: oneshot. trapezoid: shutdown, run once on the way down."
      "  %% circles are the drawing's, not units: where the boot, the shutdown and each user's"
      "  %% tree begin. Their dotted edges lead to what requires nothing."
      "  classDef service fill:#0b3b57,stroke:#3b9fd9,color:#e6f4ff"
      "  classDef oneshot fill:#2e2712,stroke:#a98520,color:#fdf3d8"
      "  classDef shutdown fill:#2a1b3d,stroke:#8b6cc4,color:#efe7fb"
      "  classDef entry fill:#1f2933,stroke:#9aa5b1,color:#f5f7fa"
      ""
      "  ${startId}((start)):::entry"
    ]
    ++ lib.optional (firstDown != [ ]) "  ${stopId}((stop)):::entry"

    # nodes before edges, so each node gets its shape from its declaration
    ++ lib.mapAttrsToList (name: unit: "  ${nodeFor name unit}") enabled
    ++ [ "" ]
    ++ map (r: "  ${startId} -.-> ${unitId r}") roots
    ++ map (r: "  ${stopId} -.-> ${unitId r}") firstDown
    ++ map (e: "  ${unitId e.from} --> ${unitId e.to}") (reducedEdges enabled)
    ++ [ "" ]

    ++ lib.concatLists (lib.mapAttrsToList userTree cfg.users)
    ++ [ "" ]

    # Invisible links, a layout hint only. Without them user trees overlap the system graph.
    ++ map (user: "  ${idOf "s_" user}_g_session ~~~ ${startId}") (lib.attrNames cfg.users)
    ++ [ "" ]
  );
in
{
  config = {
    # nix-build -A config.system.build.serviceGraph
    system.build.serviceGraph = pkgs.writeText "service-graph-${config.networking.hostName or "harmonix"}.mmd" mermaid;
  };
}
