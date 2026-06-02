# LuaSnip — Changelog & Config Audit
_master @ 0abc8f3 (== user's pin, 2026-05-19). User is current._

## Verdict
The config works today thanks to back-compat shims, but **`history = true` is
officially deprecated** — `doc/luasnip.txt` and `DOC.md` mark it as such, and
`lua/luasnip/config.lua` only keeps it for backwards-compatibility. Replace it
with the explicit `keep_roots` / `link_roots` / `link_children` / `exit_roots`
family (`history = true` maps to all-true + `exit_roots = false`). The
`update_events`, `region_check_events`, and `add_snippets(ft, table)` usages are
all still valid and need no change.

## Recent notable changes (CHANGELOG)
- **No `CHANGELOG.md`/`NEWS`/`HISTORY` file exists in the repo** (verified via
  `git ls-files`). The task brief assumed one; LuaSnip does *not* keep a
  conventional changelog. Change history lives in the git log + "(deprecated)"
  markers in the generated docs. The items below are drawn from the commit log
  around the pinned rev and from the docs' deprecation notes.
- `45c983cc feat!: drop support for v0.7.0.` — minimum Neovim version raised;
  README now states **Neovim >= 0.9** (`README.md:26`). Not a concern unless the
  user runs an ancient Neovim.
- `619aa653 fix(api): replace deprecated Nvim API` and `e2b79721 fix: add shim
  for deprecated vim.F.if_nil` — internal Nvim-API modernization (Nvim 0.12
  readiness). No user-facing API change.
- `0abc8f3 run tests for nvim 0.12.` (HEAD), `d23e540a fix vimscript
  evaluation.` — maintenance/test/fixes.
- **Documented deprecations relevant here** (`doc/luasnip.txt` §32
  Config-Options, lines ~3695, ~3718):
  - `history` (deprecated) → see audit below.
  - `store_selection_keys` (deprecated) → renamed to `cut_selection_keys`.
  - (`updateevents`, the old no-underscore spelling, is silently remapped to
    `update_events` in `config.lua:51-53` — not relevant to this config.)

## Current setup() options relevant to this config
Defaults from `lua/luasnip/default_config.lua` (the authoritative option table);
descriptions from `doc/luasnip.txt` §32 "Config-Options" (lines 3680-3757).

| key | default | notes |
|-----|---------|-------|
| `keep_roots` | `false` | Remember snippet-roots. Comment in source: "corresponds to legacy `history=false`". |
| `link_roots` | `false` | Link adjacent snippet-roots so you can jump between them. |
| `exit_roots` | `true` | Root exits when it reaches its last node `$0`. (Inverse of legacy `history`.) |
| `link_children` | `false` | Link child nodes. |
| `history` | _(none)_ | **Deprecated.** Back-compat shim only — sets the four keys above. |
| `update_events` | `"InsertLeave"` | When to update dependent nodes. String (split on `,`) or table both accepted. |
| `region_check_events` | `nil` (disabled) | Leave current root when cursor exits its region. `'CursorMoved'` is a documented reasonable value. |
| `delete_check_events` | `nil` (disabled) | Check if snippet was deleted; remove from history. |
| `cut_selection_keys` | `nil` | Replacement for deprecated `store_selection_keys`. |
| `enable_autosnippets` | `false` | — |
| `ext_opts` | (large default table) | Per-node highlight opts. |
| `store_selection_keys` | _(none)_ | **Deprecated** alias of `cut_selection_keys`. |

### What `history` actually does now (`lua/luasnip/config.lua:57-66`)
```lua
-- handle legacy-key history.
if user_config.history ~= nil then
    conf.keep_roots   = user_config.history        -- true
    conf.link_roots   = user_config.history        -- true
    conf.exit_roots   = not user_config.history     -- false
    conf.link_children = user_config.history        -- true
    conf.history = nil   -- unset to prevent handling twice.
end
```
So `history = true` is equivalent to:
`keep_roots = true, link_roots = true, link_children = true, exit_roots = false`.

## Config audit (option-by-option)

- ❌ **`history = true`** — Deprecated. Doc wording (`doc/luasnip.txt:3695`):
  _"`history` (deprecated): if not nil, `keep_roots`, `link_roots`, and
  `link_children` will be set to the value of `history`, and `exit_roots` will
  set to inverse value of `history`. This is just to ensure
  backwards-compatibility."_ Still functions today, but should be replaced.
  Note the docs' guidance (`DOC.md` Snippet-Insertion, lines 148-156): linking
  roots makes plain `<Tab>` jump backwards into finished snippets almost always,
  so for a normal `<Tab>` mapping they recommend keeping `link_roots` **off**
  while still setting `keep_roots` if you want roots remembered. So
  `history = true`'s `link_roots = true` may not even be what the user wants —
  worth a conscious choice rather than the blanket legacy flag.
- ✅ **`update_events = "TextChanged,TextChangedI"`** — Valid. String form is
  explicitly supported (`config.lua:87-92` splits on `,`); the docs even use
  exactly this string as the "update on every change" example
  (`doc/luasnip.txt:3699-3700`). The table form
  `{ "TextChanged", "TextChangedI" }` is equally valid if you prefer it.
- ✅ **`region_check_events = "CursorMoved"`** — Valid. Disabled by default;
  `'CursorMoved'` is one of the documented suggested values
  (`doc/luasnip.txt:3708-3710`).
- ✅ **`ls.add_snippets(ft, require("snippets." .. ft))`** — Valid. See next
  section.

## add_snippets signature
Authoritative signature (`lua/luasnip/init.lua:1254`, doc tag
`*luasnip-api-add_snippets*`):
```
add_snippets(ft?, snippets, opts?)
```
- `ft?` (string|nil): the filetype. If `nil`, `snippets` must instead be a table
  mapping filetype → list. The user passes an explicit `ft` string + a flat list
  table — this is the current, correct 2-arg form.
- `snippets` (`LuaSnip.Addable[]` or `{[ft]: LuaSnip.Addable[]}`): the snippet
  list. The user's `require("snippets." .. ft)` returning a list table is fine.
- `opts?` (`LuaSnip.Opts.AddSnippets`, optional) — fields (`init.lua:1221-1238`):
  - `type` (`"snippets"|"autosnippets"`, default `"snippets"`)
  - `key` (string) — uniquely identifies the call; re-adding with the same key
    replaces the previous set. Useful for hot-reloading snippet files.
  - `override_priority` (integer), `default_priority` (integer, default 1000)
  - `refresh_notify` (boolean, default true)

The user does not pass `opts`, which is fine. If they ever want reliable
reloading of a per-filetype file, add `{ key = "snippets." .. ft }`.

## jsregexp / `make install_jsregexp`
Still **optional**, not required. README labels the build step "install jsregexp
(optional!)" (`README.md:38,48`) and lists it under optional requirements
(`README.md:27`). It is only needed for LSP-style
**variable/placeholder transformations** (ECMAScript regex transforms) and for
the `"ecma"`-style `trigEngine` (`DOC.md:244-245, 2567-2589`). Per
`DOC.md:2589`: _"If `jsregexp` is not available, transformations are replaced by
a simple copy."_ Keeping `make install_jsregexp` in the install step is the
recommended setup if you use any transformations; otherwise harmless.

## Recommended changes
Minimal, single edit — replace the deprecated `history` key with the explicit
root options. Equivalent-behavior drop-in (matches what `history = true` expands
to):
```lua
ls.setup({
    keep_roots = true,
    link_roots = true,
    link_children = true,
    exit_roots = false,
    update_events = "TextChanged,TextChangedI",
    region_check_events = "CursorMoved",
})
```
If the user actually wants the doc-recommended super-tab behavior (remember
roots but don't auto-jump back into finished ones on plain `<Tab>`), prefer:
```lua
ls.setup({
    keep_roots = true,
    link_roots = false,   -- recommended off for a normal <Tab> mapping (DOC.md:148-156)
    link_children = true,
    exit_roots = false,
    update_events = "TextChanged,TextChangedI",
    region_check_events = "CursorMoved",
})
```
No other changes needed. `update_events`, `region_check_events`, the
`add_snippets` call, and the `make install_jsregexp` build step are all current.
