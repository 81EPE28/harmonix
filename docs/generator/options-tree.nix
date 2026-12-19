# Walks an evaluated option set and returns it as a tree, keeping the nesting
# that `lib.optionAttrSetToDocList` flattens away.
#
# Unlike `nixosOptionsDoc`, sub-options are also found behind `either`,
# `oneOf`, `coercedTo` and `functionTo`, and each block of sub-options records
# the type it came from (`via`), so `rlimit = { nofile = 1024; }` and
# `rlimit = { nofile = { soft = ...; hard = ...; }; }` can both be shown.
#
# Node shapes:
#   group:  { kind = "group";  name; loc; children = [ node ]; }
#   option: { kind = "option"; name; loc; type; description; declarations;
#             readOnly; default?; example?; subOptions = [ variant ]; }
#   variant (sub-options of an option):
#           { loc; via = [ string ]; children = [ node ]; }
{
  lib,
  options,
  # Turns a declaration (path or { file, line, column }) into { name, url }.
  declarationToLink,
  # How many type layers (attrsOf, listOf, either, ...) to look through for a
  # submodule before giving up. Recursive types such as `pkgs.formats.json`
  # values never reach one, so this is what stops the walk.
  maxTypeDepth ? 8,
}:
let
  inherit (lib)
    filter
    concatMap
    isOption
    isAttrs
    isBool
    attrNames
    optionalAttrs
    ;

  tryRender =
    value:
    let
      r = builtins.tryEval (lib.options.renderOptionValue value);
    in
    if r.success then r.value else null;

  # A short name for one branch of an `either`, read as "given as <label>".
  branchLabel =
    type:
    {
      listOf = "a list";
      attrsOf = "an attribute set";
      lazyAttrsOf = "an attribute set";
      submodule = "a submodule";
      attrTag = "one of its tags";
      nullOr = "a value or null";
      coercedTo = branchLabel type.nestedTypes.finalType;
      functionTo = "a function";
    }
    .${type.name or ""} or (type.description or "unspecified");

  # Every block of sub-options reachable through `type`, extending `prefix`
  # the same way `getSubOptions` would.
  subVariants =
    depth: type: prefix:
    let
      name = type.name or "";
      nested = type.nestedTypes or { };
      payload = (type.functor or { }).payload or { };
      # Branch labels: an inner `either` labels its own branches, so only
      # label results that came back without one.
      labelled = branch: map (v: if v.via == [ ] then v // { via = [ (branchLabel branch) ]; } else v);
    in
    if depth > maxTypeDepth then
      [ ]
    else if name == "attrsOf" || name == "lazyAttrsOf" then
      subVariants (depth + 1) nested.elemType (prefix ++ [ "<${payload.placeholder or "name"}>" ])
    else if name == "listOf" then
      subVariants (depth + 1) nested.elemType (prefix ++ [ "*" ])
    else if name == "nullOr" || name == "unique" then
      subVariants (depth + 1) nested.elemType prefix
    else if name == "functionTo" then
      subVariants (depth + 1) nested.elemType (prefix ++ [ "<function body>" ])
    else if name == "coercedTo" then
      subVariants (depth + 1) nested.finalType prefix
    else if name == "either" then
      labelled nested.left (subVariants (depth + 1) nested.left prefix)
      ++ labelled nested.right (subVariants (depth + 1) nested.right prefix)
    else
      let
        subs = builtins.tryEval (type.getSubOptions prefix);
      in
      if subs.success && subs.value != { } then
        [
          {
            loc = prefix;
            via = [ ];
            options = subs.value;
          }
        ]
      else
        [ ];

  optionNode =
    opt:
    let
      visible = opt.visible or true;
      showSelf = if isBool visible then visible else visible == "shallow";
      showChildren = if isBool visible then visible else visible == "transparent";

      variants = map (v: {
        inherit (v) loc via;
        children = walk v.options;
      }) (subVariants 0 opt.type opt.loc);

      hasDefault =
        opt ? defaultText
        || opt ? default
        || ((opt.type or { }).emptyValue or { }) ? value && (opt.type or { }).getSubModules or null == null;

      self = {
        kind = "option";
        name = lib.last opt.loc;
        inherit (opt) loc;
        type = opt.type.description or "unspecified";
        description = opt.description or null;
        readOnly = opt.readOnly or false;
        declarations = map declarationToLink (
          opt.declarationPositions or (filter (d: d != "<unknown-file>") opt.declarations)
        );
        subOptions = if showChildren then filter (v: v.children != [ ]) variants else [ ];
      }
      // optionalAttrs hasDefault {
        default = tryRender (opt.defaultText or opt.default or opt.type.emptyValue.value);
      }
      // optionalAttrs (opt ? example) { example = tryRender opt.example; };
    in
    if opt.internal or false then
      [ ]
    else if showSelf then
      [ self ]
    # `visible = "transparent"`: hide the option, keep its sub-options.
    else
      concatMap (v: v.children) self.subOptions;

  walk =
    set:
    concatMap (
      attr:
      let
        value = set.${attr};
      in
      if attr == "_module" || attr == "_freeformOptions" then
        [ ]
      else if isOption value then
        optionNode value
      else if isAttrs value then
        let
          children = walk value;
        in
        if children == [ ] then
          [ ]
        else
          [
            {
              kind = "group";
              name = attr;
              # The first child's loc minus its own name.
              loc = lib.init (lib.head children).loc;
              inherit children;
            }
          ]
      else
        [ ]
    ) (attrNames set);
in
walk options
