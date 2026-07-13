# 07 — anchor

The YAML/Helm experience, rolled from first principles: filetype detection
(vim-helm's rules, done natively), treesitter-based **two-world styling**
(yaml structure vs go-template logic), readability decorations in the
render-markdown spirit, **inline values hints** (the feature helm-ls doesn't
have), yamlls schema commands (yaml-companion's core, minus the bloat), and a
live `helm template` preview split. Shared rules: see [README.md](README.md).
This work item's agreed exception to the standalone rule: the package is
**self-contained** — it ships its own `lsp/` server configs and soft-touches
nvim-treesitter (`pcall`-guarded) to ensure parsers; every external touchpoint
degrades silently and is reported by `:checkhealth anchor`.

Prior art (crocs-tracked for reference during implementation): `vim-helm`
(ftdetect), `yaml-companion.nvim` (yamlls custom requests),
`tree-sitter-go-template` (grammar node names), `yaml.nvim`.

## Behavior

### Filetype detection (`vim.filetype.add` from the entry)

- A file whose path contains `/templates/` with extension `.yaml|.yml|.tpl|.txt`
  **and** a readable `Chart.yaml` at the prefix before `/templates/` → `helm`.
  Covers `deployment.yaml`, `_helpers.tpl`, `NOTES.txt`. When the path has
  several `/templates/` segments, try each split rightmost-first, first
  `Chart.yaml` hit wins (nested `charts/*/templates/`).
- `values*.yaml` with a sibling `Chart.yaml` → compound ft `yaml.helm-values`
  (helm-ls attaches there for cross-file references/completion; stricter than
  vim-helm's global `values*.yaml` autocmd — no chart, no compound ft).
- `Chart.yaml`/`Chart.lock` stay plain `yaml`. No `helmfile*`/`*.gotmpl`
  patterns — helmfile is not in this toolbox.
- `vim.treesitter.language.register("yaml", "yaml.helm-values")` so the
  compound ft resolves to the yaml parser. `get_lang("helm")` falls back to
  `"helm"` on its own; the config's FileType auto-installer
  (`after/plugin/treesitter.lua`) then installs it from nvim-treesitter.
  Belt-and-suspenders: on the first helm/yaml buffer of the session,
  `pcall(require, "nvim-treesitter")` and kick `install({ "yaml", "helm" })`
  (async, not awaited, never blocks, absent manager = no-op).
- `ftplugin/helm.lua` in the package: `commentstring = "{{/* %s */}}"`.

### Two-world styling (helm buffers)

- Base highlighting comes from nvim-treesitter's `helm` parser (the
  go-template grammar, `dialects/helm`) and its queries: sprig/helm builtins
  → `@function.builtin`, `.Values`/`.Chart`/`.Release`/`.Capabilities`/
  `.Files`/`.Subcharts`/`.Template` → `@constant.builtin`, fields →
  `@variable.member`, `{{` `}}` `{{-` `-}}` → `@punctuation.bracket` (all
  priority 110), yaml injected (combined) into the text between actions,
  regex/json/yaml injected into `regexMatch`/`fromJson`/`fromYaml` string
  args. The plugin adds no fg colors — the palette is macchiato's job
  post-merge via per-language capture groups (`@punctuation.bracket.helm`
  dimmed hard, template code in its own accent family; see follow-ups).
- The `{{ … }}` spans carry `@anchor.template` at priority 105: above the
  injected yaml (100), below gotmpl's fg captures (110). Grammar reality
  made this a Lua concern rather than a query file: bare pipeline actions
  have **no wrapper node** (the hidden `_pipeline_action` splices its
  children into the parent) and control actions span their **entire body**
  — so the spans come from pairing the anonymous `{{`/`{{-`/`}}`/`-}}`
  delimiter tokens in document order inside the decoration engine. The
  group ships **empty** — fg-only design on a transparent background,
  deliberately no tint. Setting a `bg` on `@anchor.template` in macchiato
  later is the one-line tint experiment; nothing else moves.

### Readability decorations (fts `yaml`, `helm`, `yaml.helm-values`)

One extmark namespace per concern (`anchor.seams`, `anchor.footguns`,
`anchor.topkeys`, `anchor.hints`); repaint = clear namespace + requery,
driven by `BufWinEnter`, `TextChanged`, `InsertLeave` (nothing on the
per-keystroke path), debounced ~80ms through a single per-buffer `uv` timer
(stopped and closed on `BufWipeout`/teardown, per shared rules). Bigfile
valve: past `bigfile.lines`/`bigfile.bytes` all decorations and hints stay
off for the buffer; detection and LSP are unaffected.

- **Document seams** — every `---` document marker renders as a full-width
  horizontal rule: the marker itself gets `AnchorDocLine`, an overlay
  `virt_text` continues `─` from col 3 (fixed 300-char rule; overlay clips
  at the window edge, no wrap). Markers are found by querying the yaml
  tree's anonymous `"---"` tokens — a `---` line inside a block scalar is
  content, not a seam; fall back to a line-regex only when no parser.
- **Footguns** — `AnchorFootgun` (undercurl):
  - Unquoted plain scalars matching `yes|no|on|off` (any case) in **value**
    position of a `block_mapping_pair` — booleans in YAML 1.1, strings in
    1.2, the Norway problem. Quoted scalars are exempt; **key** position is
    exempt (GitHub workflows' `on:` stays quiet); single-letter `y`/`n`
    deliberately excluded (go-yaml v2 dropped them; pure noise).
  - Tabs in indentation (`^ *\t`, plain line scan — YAML forbids them);
    flag the tab span.
- **Top-level keys** — keys of the root mapping of each document (depth
  computed from treesitter ancestry, pure-testable; col-0 fallback) get
  `AnchorTopKey`: `apiVersion:`, `kind:`, `spec:` read as section headers,
  per document in multi-doc files. Applies to injected yaml trees in helm
  buffers too.

### Values hints (ft `helm` only) — the marquee

- The helm tree is queried for static `.Values` selector chains — both
  `{{ .Values.image.tag }}` and `{{ $.Values.image.tag }}` forms; the
  dotted path is the chain of `field_identifier`s. Computed access
  (`index .Values "x"`, `tpl`, `include` indirection) is skipped, not
  guessed.
- Each ref renders one inline `virt_text` chunk after the closing `}}` of
  its enclosing action, in source order: `≔ <value>` in `AnchorHint`, or
  `∅` in `AnchorHintMissing` when the path doesn't resolve (typo catcher).
  Value rendering: scalars trimmed to `hints.max_width` cells with `…`,
  newlines shown as `␤`; mappings render `{…}`; sequences `[n]`.
- Source of truth: `<chart root>/values.yaml` (`hints.values_file`),
  parsed with the yaml treesitter parser into a Lua table — two pure
  functions: `parse(src) → table|nil` and `resolve(table, path) → found,
  value`. Scalar typing per YAML core schema (int/float/bool/null), else
  string; duplicate keys last-wins.
- Cache per chart root keyed by mtime (`uv.fs_stat`), invalidated by
  `BufWritePost values*.yaml` under that root — writing values updates
  hints in every open template of the chart on the next debounced repaint.
- On by default; `:HelmValues` toggles globally and repaints all helm
  buffers. No LSP involved anywhere in this feature.

### Schema commands (fts `yaml`, `yaml.helm-values`)

- `:YamlSchema` — request `yaml/get/jsonSchema` from the buffer's yamlls
  client, echo schema name + uri; "no schema" / "yamlls not attached"
  otherwise.
- `:YamlSchema pick` — candidate list from `yaml/get/all/jsonSchemas` when
  non-empty, else the schemastore catalog: fetched async via `vim.system`
  curl into `stdpath("cache")/anchor/catalog.json` with a
  `schema.catalog_ttl_days` TTL; offline/no-curl falls back to a small
  static list (kubernetes + common CI schemas). Selection through
  `vim.ui.select` (telescope-backed already). Applying: the plugin keeps
  one `bufnr → schema uri` store, rebuilds the client's
  `settings.yaml.schemas` from the whole store, and notifies
  `workspace/didChangeConfiguration` (mechanics mirrored from
  yaml-companion's `lsp/requests.lua` + `context.lua`).
- **Kubernetes autodetect** (`schema.kubernetes_autodetect`): on yamlls
  attach, sniff the first 64 lines for `^apiVersion:` and `^kind:` — k8s
  manifests have no filename convention, so catalog matching never finds
  them. A hit applies the kubernetes schema through the same store (an
  explicit pick overrides it). Pure-testable sniff.

### Render preview

- `:HelmPreview` toggles a right `vsplit` scratch buffer
  (`anchor://preview`, `buftype=nofile`, `bufhidden=wipe`, no swap,
  `ft=yaml` — our own decorations dogfood there), buffer-local nowait `q`
  closes. One preview at a time; invoking from another chart retargets it.
- Scope: invoked from `templates/**.yaml|.yml` → `helm template <root>
  --show-only templates/<rel>`; from any other chart file (`values*.yaml`,
  `Chart.yaml`, `*.tpl`, `NOTES.txt`) → whole chart. No chart root or no
  `helm` executable → single `vim.notify`, no split.
- **Live while open**: an `anchorpreview` augroup watches `BufWritePost`
  for files under the chart root, debounces `preview.debounce_ms`, runs
  `vim.system` (`cwd` = chart root), and on exit (scheduled) replaces the
  buffer content if the window still exists — cursor restored by line when
  possible. Non-zero exit → buffer shows `# helm template failed (exit N)`
  followed by stderr verbatim.
- Teardown on `WinClosed`/`BufWipeout`: augroup deleted, timer stopped and
  closed, state dropped; re-entrant safe. Closing is the whole cleanup —
  "throwaway" is the lifetime, not the freshness.

### LSP wiring (self-contained)

- `lsp/helm_ls.lua`: `cmd = { "helm_ls", "serve" }`, `filetypes = { "helm",
  "yaml.helm-values" }`, `root_markers = { "Chart.yaml" }`; helm-ls drives
  its own yamlls integration for template buffers when
  `yaml-language-server` is on PATH.
- `lsp/yamlls.lua`: `cmd = { "yaml-language-server", "--stdio" }`,
  `filetypes = { "yaml" }` (exact ft match means it never doubles up on
  `yaml.helm-values` — helm_ls owns those), `root_markers = { ".git" }`,
  `settings.yaml.schemaStore.enable = true`,
  `settings.redhat.telemetry.enabled = false`.
- The entry calls `vim.lsp.enable` per server, gated on
  `vim.fn.executable(cmd[1])` — missing binaries mean silent skip at
  startup and a line in `:checkhealth anchor`. `lsp/` dirs merge across
  runtimepath natively, so the package's configs are first-class.
- Free wins once attached (not plugin code): hover shows values docs, blink
  completion (`lsp` source already default), helm-lint + schema
  diagnostics, `gd` into `values.yaml` (LspAttach keymap on main), and the
  breadcrumbs plugin lights up via documentSymbol in yaml and helm buffers.

## Config (defaults)

````lua
require("anchor").setup {
    detect = true,                    -- filetype patterns + language registration
    lsp = true,                       -- enable helm_ls/yamlls (executable-guarded)
    decorations = {
        seams = true,
        footguns = true,
        top_keys = true,
    },
    hints = {
        enabled = true,
        values_file = "values.yaml",  -- resolved against the chart root
        max_width = 40,
    },
    schema = {
        kubernetes_autodetect = true,
        catalog_ttl_days = 7,
    },
    preview = {
        split = "vsplit",
        debounce_ms = 150,
    },
    bigfile = { lines = 4000, bytes = 512 * 1024 },
}
````

## Files

```
pack/dev/start/anchor/
  plugin/anchor.lua        -- entry: load guard, defaults
  ftplugin/helm.lua        -- commentstring
  lsp/helm_ls.lua
  lsp/yamlls.lua
  lua/anchor/init.lua      -- config, setup, wiring: hl defaults, autocmds, lsp enable, commands
  lua/anchor/detect.lua    -- ft decision + chart-root discovery (pure core)
  lua/anchor/decor.lua     -- repaint engine: seams/footguns/topkeys/template spans
  lua/anchor/values.lua    -- yaml→table parse, path resolve, hint extraction (pure core)
  lua/anchor/schema.lua    -- yamlls requests, catalog cache, picker, k8s sniff
  lua/anchor/preview.lua   -- helm template split lifecycle
  lua/anchor/health.lua    -- :checkhealth anchor
  test/                    -- headless specs + runner + fake helm shim (test/bin/helm)
```

## Implementation notes (verified against nvim 0.12.4 / nvim-treesitter main)

- Parser availability verified in nvim-treesitter `main`
  `lua/nvim-treesitter/parsers.lua`: `gotmpl` (:802), `helm` (:913,
  `location = "dialects/helm"` of ngalaiko/tree-sitter-go-template),
  `yaml` (:2639). helm queries `; inherits: gotmpl` and add the sprig
  builtin + `.Values`-family captures at priority 110.
- The config's FileType auto-installer covers new fts because
  `vim.treesitter.language.get_lang(ft)` falls back to the ft name; only
  the compound `yaml.helm-values` needs an explicit `language.register`.
- `lsp/<name>.lua` merge across runtimepath: `:h lsp.txt` ("The merged
  configuration of all `lsp/<config>.lua` files in 'runtimepath'"), so a
  start-package `lsp/` dir participates exactly like the config's own.
  `vim.lsp.enable` calls are additive with `plugin/lsp.lua` on main.
- yamlls custom methods verified in yaml-companion
  `lua/yaml-companion/lsp/requests.lua`: `yaml/get/jsonSchema` (:16),
  `yaml/get/all/jsonSchemas` (:9).
- helm-ls does **not** bundle yamlls (separate `yaml-language-server`
  install; both on brew). helm-ls has no inlay hints — the values hints
  feature overlaps nothing.
- `@anchor.template` at priority 105 layers correctly: highlight merging
  takes unset attributes from lower-priority entries, so a future bg on the
  group shows through the fg-only captures above it.
- All decoration groups are fg/underline-only by default — macchiato's
  `Normal` is transparent (`bg = NONE`); solid blocks are a colorscheme
  decision, never a plugin default.
- Chart-root discovery (path prefix before `/templates/`, else walk up to
  `Chart.yaml` via `vim.fs.root`-style search bounded at `$HOME`) is one
  shared pure function used by detection, hints, and preview.
- Chart-relative path identity runs in **realpath space**
  (`vim.uv.fs_realpath`, normalize fallback): macOS `/var` → `/private/var`
  and symlinked chart dirs otherwise kill the preview's refresh prefix
  check and fragment the hints cache keys.
- `:HelmPreview` refresh must guard against the window closing mid-render
  (`vim.system` exit callback is scheduled; re-check `win`/`buf` validity
  before writing) and must not fire on the preview buffer's own events
  (`buftype=nofile` never triggers `BufWritePost`, which suffices).
- Nothing this plugin does sits on a typing-path expr mapping; worst case
  cost is a debounced full-buffer requery, and the bigfile valve caps that.

## Known limitations (accepted)

- Values hints resolve the chart root's `values.yaml` only: no parent-chart
  overrides, no `global:` scoping into subcharts, no `--set`/`-f` overlays.
- A chart with no values file shows no hints at all (absence of data is not
  "every path missing" — all-∅ would be noise).
- `:YamlSchema` asked within the first moments after attach can report "no
  schema" while the server is still resolving; asking again settles it.
- Only static `.Values` chains are hinted; computed access is skipped.
- Helm detection needs `Chart.yaml` on disk — a not-yet-saved new chart
  opens as `yaml` until it exists.
- Schema picks are session-scoped per buffer; no persistence.
- Preview renders with default values only.

## Highlight groups (all `default = true`; styled in macchiato post-merge)

- `@anchor.template` — `{}` (empty on purpose: the action-span tint hook).
- `AnchorDocLine` → links `WinSeparator` — seam rule + `---` marker.
- `AnchorTopKey` → links `Title` — root-mapping keys.
- `AnchorFootgun` → links `DiagnosticUnderlineWarn` — Norway scalars, tabs.
- `AnchorHint` → links `LspInlayHint` — resolved values.
- `AnchorHintMissing` → links `DiagnosticVirtualTextWarn` — the `∅` marker.

## Acceptance criteria

- [ ] `templates/deployment.yaml` in a chart opens as `helm`; the helm
      parser attaches (auto-install path verified from a cold parser dir);
      yaml between actions is highlighted; builtins and `.Values` read
      distinctly. The same path without a `Chart.yaml` ancestor stays
      `yaml`. `_helpers.tpl` and `NOTES.txt` in a chart → `helm`.
- [ ] `values.yaml` next to `Chart.yaml` → `yaml.helm-values`, yaml
      treesitter attached; elsewhere → plain `yaml`.
- [ ] Every `---` document marker renders as a full-width seam; a `---`
      line inside a block scalar does not.
- [ ] `enabled: yes` / `switch: On` undercurled; `enabled: "yes"`, `on:`
      (key position), and `y:` are quiet. A tab hiding in indentation is
      flagged.
- [ ] Root-mapping keys are emphasized per document in a multi-doc file;
      nested keys are not.
- [ ] `{{ .Values.image.repository }}` shows `≔ nginx`;
      `{{ $.Values.image.tag }}` resolves too; a typo'd path shows `∅`;
      `:w` on `values.yaml` refreshes hints in open templates;
      `:HelmValues` toggles globally; `index .Values "x"` produces no hint.
- [ ] `:YamlSchema` names the schema yamlls matched for a
      `.github/workflows/*.yml` buffer; `:YamlSchema pick` re-pins the
      buffer and diagnostics follow; a k8s manifest with an arbitrary
      filename gets the kubernetes schema automatically on attach.
- [ ] `:HelmPreview` from a template opens the rendered manifest in a
      vsplit; `:w` in `values.yaml` live-refreshes it; a broken template
      shows helm's stderr in the split; `q` closes; reopening works; after
      close, no timers, autocmds, or state remain (verified).
- [ ] With no `helm_ls`/`yaml-language-server`/`helm` on PATH: startup is
      silent, every visual feature still works, `:checkhealth anchor`
      names each missing piece.
- [ ] A 5000-line yaml opens fast with decorations valved off.
- [ ] Load smoke: `require("anchor")` + `setup {}` succeeds headless.

## Tests

Pure (in-process `-l`): detection decision matrix (chart/non-chart/nested
`charts/*/templates/`, values variants, rightmost-`/templates/` splits) with
a stubbed readable-check; values `parse`/`resolve` fixtures (nested maps,
sequences, quoted keys, int/float/bool/null typing, empty file, duplicate
keys last-wins); hint rendering (truncation, `␤`, `∅`); footgun classifier
matrix (case, quoting, key vs value position, `y`/`n` exclusion); k8s
sniff; preview argv construction (template vs chart file vs non-chart);
schema store rebuild (autodetect entry overridden by explicit pick);
catalog TTL/fallback selection; config merge.

Query-level (need real `yaml`/`helm` parsers: the runner prepends
`~/.local/share/nvim/site` to `rtp` and **skips with a notice** when a
parser is absent, so the suite still passes on a cold machine): seam token
query against a multi-doc fixture including a block-scalar `---` trap;
root-key depth; `.Values` path extraction from a helm fixture including
`$.Values` and the `index` skip.

Behavioral (RPC child `nvim --headless --clean --listen`, beacon's
`trigger_spec.lua` pattern): decorations materialize and clear on toggle;
preview lifecycle end-to-end against a fake `helm` shim on `$PATH`
(`test/bin/helm` emitting canned manifests/stderr — no network, no real
helm); `:YamlSchema` against a mocked client whose handler table serves
`yaml/get/jsonSchema` (breadcrumbs' mock style). LSP config shape asserted
by loading `lsp/*.lua` headless (no server spawn).

## Post-merge follow-ups (not this work item)

- `lua/macchiato/init.lua`: style the `Anchor*` groups and the helm
  two-world palette — suggested starting point, tuned by eye:
  `@punctuation.bracket.helm` → `overlay0` (delimiters recede),
  `@constant.builtin.helm` → `maroon` italic (`.Values` family),
  `@function.builtin.helm` → `sapphire`, `@variable.member.helm` → `sky`,
  `@variable.helm` → `maroon`, `AnchorTopKey` → `lavender` bold,
  `AnchorDocLine` → `surface2`. Optional experiment: give
  `@anchor.template` a bg tint — one line, plugin untouched.
- `plugin/keymaps.lua` (optional): `<leader>hp` → `:HelmPreview`,
  `<leader>sy` → `:YamlSchema pick`.
- Machine setup (not repo): `brew install helm-ls yaml-language-server helm`.
- Future work item: general indent-scope guides plugin (deliberately split
  out of this one; would serve lua/go as much as yaml).
- Optional later: schema pick persistence, subchart/global values scoping.
