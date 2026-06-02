# Neovim Core — API Changelog & Config Audit
_Examined: Neovim 0.11 + 0.12 (nightly) news. User is on v0.12.2._

## Verdict
The config is fully current — every core API it uses matches the 0.12 source
signatures, and no API it touches is deprecated or removed. The two functions
flagged as risky (`vim.lsp.util.make_range_params` and
`vim.lsp.util.apply_workspace_edit`) are both correct as written. **No action
needed.** The only optional polish is a comment fix in `treesitter.start`'s
fold note (cosmetic, not an API issue).

Sources: `runtime/doc/news-0.12.txt`, `runtime/doc/news-0.11.txt`,
`runtime/doc/deprecated.txt`, and the live source under `runtime/lua/vim/`.

> Note on `news.txt`: the top-level `runtime/doc/news.txt` in master is the
> **0.13 dev** changelog (it says "since Nvim 0.12" and points to `news-0.12`
> as the previous release). For a user on 0.12.2, the authoritative files are
> `news-0.12.txt` and `news-0.11.txt`. The 0.13 items are noted at the end as a
> heads-up only.

## Notable changes in 0.11 → 0.12 relevant to this config

### vim.lsp (config-driven servers)
- **0.11**: `vim.lsp.config()` and `vim.lsp.enable()` added; "configurations can
  be specified in `lsp/<name>.lua`" (news-0.11, LSP). This is exactly the
  config's pattern.
- **0.11**: "Functions in `vim.lsp.Client` can now be called as methods"
  (news-0.11, LSP) — i.e. `client:supports_method()`, `client:request_sync()`,
  `client:exec_cmd()`. The dot-style equivalents (`client.supports_method` etc.)
  were deprecated in 0.11 (deprecated.txt, target removal **0.13**).
- **0.11 BREAKING**: "`make_position_params()`, `make_range_params()` and
  `make_given_range_params()` now require the `position_encoding` parameter"
  (news-0.11, LSP). Confirmed in source: `M.make_range_params(win, position_encoding)`.
- **0.12 BREAKING**: JSON "null" in LSP messages is now `vim.NIL` (was `nil`);
  missing fields stay `nil`. Not exercised by this config.
- **0.12**: `vim.lsp.enable()` now "start/stops clients as necessary and detaches
  non-applicable LSP clients" (news-0.12, LSP) — improves the `vim.lsp.enable({...})`
  call, no change required.

### vim.pack (new built-in plugin manager)
- **0.12 NEW**: "Built-in plugin manager: `vim.pack`" (news-0.12, PLUGINS).
  Stable as of the user's 0.12.2. `vim.pack.add(specs, opts)` accepts plain
  string specs (GitHub URLs), confirmed in `runtime/lua/vim/pack.lua`.
- The `PackChanged` autocmd with `ev.data.spec.name`, `ev.data.kind`
  (`"install"`/`"update"`/`"delete"`), `ev.data.path`, `ev.data.active` is the
  documented contract — the config mirrors the official doc example in
  `pack.lua` almost line-for-line.
- **0.12 NEW (perf)**: "`:packadd` doesn't invalidate the cached Lua package
  path… big startuptime difference for init.lua patterns where multiple
  `:packadd` or `vim.pack.add()` calls are interspersed" (news-0.12,
  PERFORMANCE). Benefits the config's `vim.cmd.packadd 'nvim-treesitter'`.
- **0.13 dev (heads-up)**: `:packupdate`, `:packdel`, and `vim.pack.get()`
  additions are landing in 0.13 — not present in 0.12.2.

### vim.treesitter
- **0.11**: `vim.treesitter.language.add()` "returns `true` if a parser was
  loaded successfully and `nil,errmsg` otherwise instead of throwing an error"
  (news-0.11, TREESITTER). The config's `if not ...add(language) then return end`
  relies on exactly this.
- **0.11**: `vim.treesitter.language.get_lang()` "falls back to the {filetype}
  argument if no languages are explicitly registered" (news-0.11).
- **0.11**: `vim.treesitter.start()` "no longer parse[s] the tree before
  returning" (news-0.11) — cosmetic for this config; highlighting still attaches.
- **0.12 REMOVED**: `vim.treesitter.get_parser()` now returns `nil` on failure
  instead of throwing (news-0.12, REMOVED). Config doesn't call `get_parser()`.

### vim.loader / vim.system / vim.cmd
- `vim.loader.enable()`, `vim.system(cmd, opts):wait()`, `vim.cmd.colorscheme`,
  `vim.cmd.packadd`, `vim.cmd 'TSUpdate'` — no signature changes in 0.11/0.12.
  `vim.system(...):wait()` appears verbatim in the 0.12 news as a current
  example (news-0.12 EDITOR, line 172).

## Deprecations & removals that could affect this config

| Deprecated / changed API | Replacement | Removal version | Used by this config? |
|---|---|---|---|
| `client.supports_method()` (dot form) | `Client:supports_method()` (colon) | 0.13 | No — config already uses colon form ✅ |
| `client.request_sync()` (dot form) | `Client:request_sync()` (colon) | 0.13 | No — config uses colon form ✅ |
| `vim.lsp.buf.execute_command()` | `Client:exec_cmd()` | (0.11-era) | No — config uses `client:exec_cmd()` ✅ |
| `make_range_params()` without `position_encoding` | pass `position_encoding` | required since 0.11 | Config passes `client.offset_encoding` ✅ |
| `vim.lsp.util.stylize_markdown()` | `vim.treesitter.start()` + conceallevel | 0.14 | No |
| `vim.lsp.util.character_offset()` | `vim.str_utfindex()` | 0.14 | No |
| `vim.lsp.semantic_tokens.start/stop()` | `...enable(true/false)` | 0.13 | No |
| `vim.diagnostic.goto_next/prev()` | `vim.diagnostic.jump()` | 0.13 | No |
| `vim.highlight` → `vim.hl` | `vim.hl` | (renamed 0.11) | No |
| `vim.lsp.util.apply_workspace_edit()` | **not deprecated** | — | Yes — still current ✅ |

`apply_workspace_edit` is **not** in `deprecated.txt`. It exists in
`runtime/lua/vim/lsp/util.lua` (`function M.apply_workspace_edit(workspace_edit,
position_encoding)`) and is still called internally by `buf.lua`/`handlers.lua`.
Keep using it.

## Config audit (API-by-API)

### init.lua
- `vim.loader.enable()` — ✅ current.
- `vim.cmd.colorscheme "macchiato"` — ✅ current.

### plugin/plugins.lua
- `vim.pack.add({ <url strings> })` — ✅ current. String specs accepted by
  `vim.pack.add(specs, opts)`.
- `nvim_create_autocmd('PackChanged', ...)` reading `ev.data.spec.name`,
  `ev.data.kind`, `ev.data.active`, `ev.data.path` — ✅ current; matches the
  documented event contract in `pack.lua`.
- `vim.system(cmd, { cwd = cwd }):wait()` — ✅ current.
- `vim.cmd.packadd 'nvim-treesitter'`, `vim.cmd 'TSUpdate'` — ✅ current (TSUpdate
  is an nvim-treesitter plugin command, not core; unaffected by core changes).

### plugin/lsp.lua
- `vim.lsp.enable({ "gopls", "lua_ls", "marksman" })` + `lsp/<name>.lua`
  auto-load — ✅ current (the intended 0.11+ pattern).
- `nvim_create_autocmd("LspAttach", ...)` + `vim.lsp.get_client_by_id(args.data.client_id)`
  — ✅ current.
- `client:supports_method("textDocument/...")` — ✅ current colon-method form.
  Source: `function Client:supports_method(method, bufnr?)` — `bufnr` is
  optional, so omitting it is fine.
- `vim.lsp.inlay_hint.enable(true, { bufnr = bufnr })` and
  `vim.lsp.inlay_hint.is_enabled({ bufnr = bufnr })` — ✅ current. Source:
  `M.enable(enable, filter?)` / `M.is_enabled(filter?)` with
  `vim.lsp.inlay_hint.enable.Filter` having `bufnr integer?`.
- `vim.lsp.buf.format()` / `vim.lsp.buf.format({ bufnr = ..., async = false, id = ... })`
  / `vim.lsp.buf.definition` — ✅ current.
- **`vim.lsp.util.make_range_params(0, client.offset_encoding)`** — ✅ **correct.**
  Source: `function M.make_range_params(win, position_encoding)`. First arg is a
  **window-ID** (`0` = current window — valid, `win = win or 0`), second is the
  required `position_encoding`. The config passes `client.offset_encoding`,
  which is the right value. (Note: the arg name in code is `position_encoding`
  but `client.offset_encoding` holds the same value — encoding strings match.)
- **`vim.lsp.util.apply_workspace_edit(action.edit, client.offset_encoding)`** —
  ✅ **correct and NOT deprecated.** Signature is
  `M.apply_workspace_edit(workspace_edit, position_encoding)`; `position_encoding`
  is required (the source validates it). Keep as-is.
- `client:request_sync("textDocument/codeAction", params, 1000, bufnr)` — ✅
  current. Source: `Client:request_sync(method, params, timeout_ms, bufnr)`.
- `client:exec_cmd(...)` — ✅ current. Source: `Client:exec_cmd(cmd, context?, handler?)`.

### after/plugin/treesitter.lua
- `vim.treesitter.language.add(language)` used as truthy check — ✅ current
  (returns `true` / `nil,errmsg` since 0.11).
- `vim.treesitter.language.get_lang(filetype)` — ✅ current.
- `vim.treesitter.start(buf, language)` — ✅ current.
- `vim.treesitter.query.get(language, 'indents')` — ✅ current.
- `vim.treesitter.foldexpr()` (commented out) — ✅ still valid if re-enabled.
- `vim.bo.indentexpr = "v:lua.require'nvim-treesitter'.indentexpr()"` — ✅
  nvim-treesitter API, not core; unaffected.

## Recommended changes
**None required.** Every core API the config uses is current on Neovim 0.12.2,
including the two functions specifically flagged
(`vim.lsp.util.make_range_params` and `vim.lsp.util.apply_workspace_edit`),
which are both correct as written and not deprecated.

Optional, cosmetic only — `after/plugin/treesitter.lua:13-15` comments suggest
`vim.wo.foldexpr = 'v:lua.vim.treesitter.foldexpr()'`. That still works, but if
you ever enable it, note `vim.treesitter.start()` no longer pre-parses the tree
(news-0.11); folds populate lazily on first parse. No code change needed unless
you uncomment it and want eager folds (then call `:lua vim.treesitter.get_parser(0):parse()`).

_Unverified items: none — all claims above were checked against
`runtime/doc/news-0.11.txt`, `news-0.12.txt`, `deprecated.txt`, and the live
source in `runtime/lua/vim/lsp/{util,client,inlay_hint}.lua` and
`runtime/lua/vim/pack.lua`._
