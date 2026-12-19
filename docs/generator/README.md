# docs generator

Builds the finix site (manual and options) with `nix-build ./docs`.

- `options-tree.nix` walks the evaluated modules and returns the options as a
  **tree**, not the flat list `nixosOptionsDoc` gives. It also finds
  sub-options behind `either`/`oneOf`/`coercedTo`/`functionTo`, which
  `nixosOptionsDoc` skips (e.g. `finit.rlimits.<name>.soft`), and records
  which branch each block came from (`via`).
- `render.py` turns that tree and `../manual/*.md` into static HTML.
  Sub-options are drawn nested under the option that holds them, deep levels
  start folded, and each page has an outline of the same tree.
- `static/` holds the stylesheet and the search script.

To look at the tree itself: `nix-build ./docs -A optionsTreeJSON`.

Markdown supports CommonMark plus tables, `::: {.note}` blocks, GitHub
`> [!NOTE]` alerts and the `{option}`, `{manpage}`, `{file}`, `{command}`,
`{env}` and `{var}` roles. Links to the old
`finix-community.github.io/finix/options.html#option-…` pages are rewritten
to the new option pages, and `/options.html` redirects old anchors.
