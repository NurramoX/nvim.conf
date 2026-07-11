# 03 — breadcrumbs

Winbar breadcrumbs: `dir/file › Class › method`, derived from LSP document
symbols, updating with the cursor. Inspired by lspsaga's `symbol_in_winbar`;
reimplemented minimally. Shared rules: see [README.md](README.md).

## Behavior

- On `LspAttach`: if a cache entry for the buffer exists, bail (first
  documentSymbol-capable client wins; record its `client_id`). Otherwise
  arm per-buffer autocmds, **render immediately** (the file segment paints
  before any response), and request `textDocument/documentSymbol`.
  Warm-up: servers answer that first request with errors or null/empty
  while still indexing, and without an edit no didChange ever re-triggers —
  retry through error/empty responses (debounced, at most 5 times) until
  the first non-empty tree arrives; stop retrying after the first success.
- Refresh: buffer-local `LspNotify` autocmd filtered to
  `args.data.method == "textDocument/didChange"` **and**
  `args.data.client_id == cached client_id`, debounced 500ms (one-shot uv
  timer per buffer), then re-request. Stale-while-revalidate applies to
  in-flight requests and errors only: a **successful `null` result is the
  LSP shape for "no symbols" and clears the cached tree** (or deleted
  symbols linger forever). Never let a pending flag block future
  refreshes.
- Render on: buffer-local `CursorMoved` (resolve path from cache — cheap,
  no debounce needed), after each refresh (current window only), and on
  `WinNew`/`WinEnter`/`BufWinEnter` (see window hygiene below — WinNew is
  required because an `enter=false` float fires neither of the other two
  and would keep an inherited winbar).
- Cursor→path: walk the cached tree recursively; a node matches when
  `line0 >= range.start.line and line0 <= range["end"].line` using the full
  `range` (never `selectionRange` — it only covers the name token). Linear
  scan over siblings (the LSP spec does not guarantee sibling order;
  lspsaga's binary search silently fails on unsorted servers).
- Both response shapes: hierarchical `DocumentSymbol[]`
  (`range`/`children`) and flat `SymbolInformation[]` (`location.range`,
  `containerName`, no children — render container + symbol, no recursion).
  Detect via `result[1].range` vs `result[1].location`.
- Applicability: skip floating windows
  (`nvim_win_get_config(win).relative ~= ""`), any `buftype ~= ""`, and
  configured ignore filetypes. Current window only.
- `:Breadcrumbs toggle` (also `enable`/`disable`) — disable must clear
  winbars in every window we set, remove all autocmds, drop caches.
- On `LspDetach` (of the cached client): drop cache, remove per-buffer
  autocmds, **clear the winbar string** in affected windows (lspsaga leaves
  it stale).

## Config (defaults)

```lua
require("breadcrumbs").setup {
    separator = " › ",
    show_file = true,
    folder_level = 1,          -- parent dirs before the filename; 0 = filename only
    request_debounce = 500,    -- ms, didChange -> re-request
    max_width_ratio = 0.9,     -- of window width, then head-truncate with "…"
    ignore_ft = {},
    kinds = nil,               -- optional per-kind {icon, hl} override table
}
```

## Files

```
pack/dev/start/breadcrumbs/
  plugin/breadcrumbs.lua
  lua/breadcrumbs/init.lua    -- may split e.g. kinds.lua, render.lua
  test/
```

## Implementation notes (verified on nvim 0.12.2)

- **Requesting**: pick the client once —
  `vim.lsp.get_clients({ bufnr = buf, method = "textDocument/documentSymbol" })[1]`
  — then `client:request("textDocument/documentSymbol",
  { textDocument = vim.lsp.util.make_text_document_params(buf) }, handler, buf)`.
  Handler `(err, result, ctx)`; guard `nvim_buf_is_loaded(ctx.bufnr)` and
  cache-entry existence before writing (buffer can be wiped mid-flight).
- **`LspNotify` fires for every notification from every client** — the
  method + client_id filter is mandatory or you'll spam requests.
- **Setting the winbar — scope is critical**: `winbar` is a global-local
  window option; always
  `vim.api.nvim_set_option_value("winbar", str, { scope = "local", win = winid })`.
  Omitting scope sets the **global** value too — a winbar in every window.
  There is no per-(window,buffer) winbar; buffer-sensitivity comes from your
  autocmds.
- **Window hygiene**: `:split` copies the window-local winbar (and
  window-local vars) to the new window. Mark windows you set via
  `vim.w[winid].breadcrumbs_set = true`. On `WinEnter`/`BufWinEnter`:
  attached buffer → render + mark; unattached buffer but marker present →
  clear + unmark. Height guard: `pcall` the set (a height-1 window auto-grows
  to 2 today; pcall is cheap insurance).
- **Escaping — security-relevant**: `%` in a symbol name is live statusline
  syntax; `%{...}` **executes VimL on redraw** (verified — injection by
  symbol name). Escape by doubling: `name:gsub("%%", "%%%%")`, and map
  `[\n\r\t]` to a space. Escape into a local — lspsaga mutates the cached
  `node.name` in place (and *strips* `%` instead of escaping; both wrong).
  Same doubling for file-path components.
- **Rendering**: segments
  `%#BreadcrumbsFolder#dir%*`, `%#BreadcrumbsFile#name%*`, then per-kind
  `%#BreadcrumbsKind<Name>#<icon><name>%*`, joined by
  `%#BreadcrumbsSep#<separator>%*`. Kind groups carry the **"Kind" infix**
  deliberately: SymbolKind 1 is named "File", which would otherwise
  collide with the filename-segment group `BreadcrumbsFile` and make the
  two unstylable independently. Kind name from
  `vim.lsp.protocol.SymbolKind[number]` (bidirectional table). Ship the
  26-entry glyph + hl-link table from the research brief (nerd glyphs are
  fine: `vim.g.have_nerd_font = true`; **no devicons dependency**). Define
  all groups with `default = true` links (e.g. KindMethod→Function,
  KindClass→Include, Sep→Comment, per the brief's lspsaga link table) —
  except kinds whose `hl` the user set explicitly in `setup()`, which are
  applied without `default` per the shared README exception.
- **Truncation**: measure `nvim_strwidth` of the **raw** text (icons, names,
  separators) before adding `%#…#` markup — never parse the rendered string
  back (lspsaga splits on `#` and miscounts names containing `#`). Over
  budget → drop leading symbol segments, prepend `"…"`.
- **Indexing**: cursor row is 1-based; LSP lines 0-based. Convert exactly
  once at resolve time (`row - 1`).
- **Timers**: one-shot uv timer per buffer; stop+close before replacing;
  close on `BufDelete`/`BufWipeout`; `vim.schedule` back to the main loop.
- **Autocmd lifecycle**: everything in per-buffer augroups
  (`Breadcrumbs<bufnr>`) plus one global augroup; delete per-buffer groups on
  detach/disable. (lspsaga leaks an ungrouped autocmd per attach and its
  toggle-off resurrects itself — don't.)

## Acceptance criteria

- [ ] Breadcrumb shows `file › Class › method` with the cursor inside a
      nested symbol; updates when moving between symbols; empty path shows
      just the file segment.
- [ ] Works with hierarchical DocumentSymbol trees AND flat
      SymbolInformation results (container + name).
- [ ] Unsorted sibling symbols still resolve correctly.
- [ ] A symbol named `a%b` renders literally; a malicious
      `%{execute(...)}` name does NOT execute (probe global stays unset).
- [ ] The global winbar option is never touched; floats never get a winbar.
- [ ] `:split` of an attached buffer behaves per spec; a window switched to
      an unattached buffer gets its inherited winbar cleared.
- [ ] Several rapid edits produce exactly one re-request after the debounce
      (counting mock server).
- [ ] `LspDetach` and `:Breadcrumbs disable` clear winbars, autocmds, caches.
- [ ] Long paths truncate from the head with `…` within the width budget.

## Tests

Pure: resolver over a fixture tree (nested hits, gaps, boundaries, before
first/after last, unsorted siblings, flat SymbolInformation shape); escaping
(`a%b` → `a%%b`, control chars stripped) plus the live injection negative
(set winbar on a real window, `:redrawstatus`, assert probe global unset);
truncation with narrow `nvim_win_set_width`. E2e with an in-process mock
server (fixed symbol tree; count documentSymbol requests for the debounce
test; stop client for the detach test). Window-scoping test asserting the
global `winbar` value stays `""`.

## Post-merge follow-ups (not this work item)

- Suggested keymap-free UX: nothing to map; optionally override
  `BreadcrumbsKind<Name>` / `BreadcrumbsFile` / `BreadcrumbsFolder` /
  `BreadcrumbsSep` groups in `lua/macchiato/init.lua`.
