# nvim-treesitter — API Changelog & Config Audit
_Branch: main @ 4916d659 (== user's pin, 2026-04-03). User is current._

## Verdict
The config is correct and matches current main-branch recommendations — every
call the user makes is a real, current public API with the right arguments.
`:TSUpdate` still exists on `main` (it now maps to `require('nvim-treesitter').update()`),
so the `PackChanged` build hook is fine. No deprecated functions exist in the
codebase (zero `vim.deprecate` calls). No changes required.

## master → main: what changed
- This is a full, incompatible rewrite. The README explicitly says: "Treat
  this as a different plugin you need to set up from scratch" (README.md:13).
  The old `master` branch is locked but kept for Nvim 0.11 backward compat.
- **Removed**: the old `require('nvim-treesitter.configs').setup{ ensure_installed=…, highlight=…, indent=… }`
  entrypoint and all bundled "modules". There is no `configs` module on `main`.
  The only `setup()` is `require('nvim-treesitter').setup{ install_dir = … }`,
  whose sole documented option is `install_dir` (config.lua:5-23, doc:92-104).
  `setup()` is optional ("You do not need to call `setup`", README.md:50).
- **New model**: the plugin is now just a parser/query installer plus a
  staging ground for queries. Features are NOT auto-enabled. README.md:81:
  "**These are not automatically enabled.**"
- **How features are now enabled** (all in a `FileType` autocmd / `ftplugin`):
  - Highlight: `vim.treesitter.start()` — provided by Neovim core, NOT the
    plugin (README.md:83-92, doc:39-52).
  - Folds: `vim.wo[0][0].foldexpr = 'v:lua.vim.treesitter.foldexpr()'` +
    `foldmethod = 'expr'` — Neovim core (README.md:94-101).
  - Indent: `vim.bo.indentexpr = "v:lua.require'nvim-treesitter'.indentexpr()"`
    — provided by this plugin, marked **experimental** (README.md:103-111,
    doc:162-166).
  - Injections: no setup needed (README.md:113-115).
  - Locals: not used by the plugin; provided only for limited backward compat
    (README.md:117-119).
- **Requirements bumped**: Neovim 0.12.0+ (nightly), `tree-sitter-cli` 0.26.1+
  installed via a package manager (NOT npm), plus `tar`/`curl`/C compiler
  (README.md:17-22).

## Current main-branch public API
Source of truth: `lua/nvim-treesitter/init.lua` (the entire module is 31 lines;
each function just forwards to a sub-module). Confirmed against `doc/nvim-treesitter.txt`.

- `setup(opts?)` → forwards to `config.setup`. `opts.install_dir` is the only
  field (default `stdpath('data')/site`). Prepends `install_dir` to `rtp`.
- `get_available(tier?)` → `string[]`. List of installable languages. `tier`
  is an optional `integer` (1 stable, 2 unstable, 3 unmaintained, 4 unsupported).
  (config.lua:62, doc:167-173)
- `get_installed(type?)` → `string[]`. Languages installed via nvim-treesitter.
  `type` is an optional `'queries'|'parsers'`. With no arg, returns the union
  of installed parsers and queries. (config.lua:42-57, doc:175-187)
- `install(languages, opts?)` → returns an `async.Task` (because `M.install`
  is wrapped in `a.async(...)`, install.lua:544). `languages` is `string[]|string`
  (or a tier name). `opts`: `force?`, `generate?`, `max_jobs?`, `summary?`
  (install.lua:498-548, doc:106-130). No-op if already installed (unless `force`).
- `uninstall(languages, opts?)` → `async.Task`. (install.lua:614, doc:132-141)
- `update(languages?, opts?)` → `async.Task`. Re-installs parsers older than the
  manifest revision; defaults to all installed. (install.lua:553, doc:143-160)
- `indentexpr()` → number. Computes the treesitter indent for `vim.v.lnum`;
  intended for use as `'indentexpr'`. (init.lua:27-29, doc:162-166)

The Task object returned by `install`/`update`/`uninstall` (defined in
`lua/nvim-treesitter/async.lua`) supports:
- `:await(callback)` — async, non-blocking; `callback(err?, ...result)` runs
  when the task finishes (async.lua:82-92).
- `:wait(timeout?)` — synchronous/blocking; returns the result or errors on
  timeout (async.lua:152-161). README/doc use `:wait(300000)` for bootstrapping
  (README.md:68, doc:114-117).
- Also present: `:pwait`, `:cancel`/`:close`, `:status`, `:traceback`,
  `:raise_on_error` (lower-level, not needed by this config).

Commands (plugin/nvim-treesitter.lua, doc:54-87): `:TSInstall[!]`,
`:TSInstallFromGrammar`, `:TSUpdate`, `:TSUninstall`, `:TSLog`.

## Config audit (call-by-call)
File audited: `/Users/ramsy/.config/nvim/after/plugin/treesitter.lua`.
(Note: the prompt referenced `after/plugin/treesitter.lua`; the actual call set
matches what was described.)

1. ✅ `require('nvim-treesitter').install({ 'bash','c','diff','html','lua','luadoc','markdown','markdown_inline','query','vim','vimdoc','go' })` at startup.
   - Valid. `install` accepts `string[]`. Fire-and-forget at startup is fine
     (the returned Task is just discarded; install runs asynchronously). No-op
     for already-installed parsers.

2. ✅ `require('nvim-treesitter').get_available()`
   - Valid. Returns all installable languages; no arg = all tiers. Caching it
     once at top-level (as the config does) is reasonable.

3. ✅ `require('nvim-treesitter').get_installed('parsers')`
   - Valid. `type` is `'queries'|'parsers'?`. Passing `'parsers'` restricts the
     result to installed parsers (config.lua:44-55), which is exactly what you
     want before deciding whether to attach. The arg is optional but correct
     and meaningful here — keep it.

4. ✅ `require('nvim-treesitter').install(language):await(function() … end)`
   - Valid. `install` returns an `async.Task`; `:await(cb)` is the current,
     correct non-blocking method (async.lua:82). Note `cb`'s first param is
     `err` — your callback ignores args and just calls `treesitter_try_attach`,
     which is fine (it re-checks parser availability via `language.add`). If you
     ever wanted to skip attaching on failure, you could use
     `:await(function(err) if not err then … end end)`. Optional, not required.

5. ✅ `vim.bo.indentexpr = "v:lua.require'nvim-treesitter'.indentexpr()"`
   - Valid and matches the documented string verbatim (doc:165, README.md:108).
     Quote style is exactly as required ("Note the specific quotes used.").

6. ✅ Highlight via `vim.treesitter.language.add(language)` + `vim.treesitter.start(buf, language)` in a `FileType` autocmd.
   - Correct main-branch pattern: highlighting comes from Neovim core, not the
     plugin. Gating `start` on `language.add` returning truthy is a sensible
     guard. (README.md:83-92, doc:39-52)

7. ✅ `:TSUpdate` in the `PackChanged` build hook.
   - **`:TSUpdate` still exists on main** (plugin/nvim-treesitter.lua:53-60,
     doc:71-79). It is NOT removed/renamed. It forwards to
     `require('nvim-treesitter').update(fargs, { summary = true })`. The README
     and help both still recommend running it as a build step after the plugin
     updates (README.md:34-43, doc:78). Keep the hook as-is.

## Recommended changes
None needed. The config is fully aligned with the current `main` API at
`4916d659`. Everything (`install`, `get_available`, `get_installed('parsers')`,
`install():await(...)`, `indentexpr()`, manual `vim.treesitter.start`, and the
`:TSUpdate` build hook) is current and correct.

Optional, non-essential nits:
- `install(language):await(function(err) … end)` could check `err` before
  attaching, but the current unconditional attach is harmless because
  `treesitter_try_attach` re-validates with `vim.treesitter.language.add`.
- If you ever want treesitter folds, the documented enable is
  `vim.wo[0][0].foldexpr = 'v:lua.vim.treesitter.foldexpr()'` +
  `foldmethod = 'expr'` (currently commented out in your file).

_All claims above are verified against the cloned source at 4916d659
(README.md, doc/nvim-treesitter.txt, lua/nvim-treesitter/{init,config,install,async}.lua,
plugin/nvim-treesitter.lua). No CHANGELOG.md exists in the repo. No
`vim.deprecate`/deprecated markers found anywhere in lua/, plugin/, or doc/._
