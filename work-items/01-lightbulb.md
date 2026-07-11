# 01 — lightbulb

Show an indicator in the sign column when a code action is available on the
cursor line. Inspired by lspsaga's lightbulb; reimplemented from scratch
against native Neovim 0.12 APIs. Shared rules: see [README.md](README.md).

## Behavior

- On `LspAttach` of a client supporting `textDocument/codeAction` (and not
  ignored by config), arm a per-buffer `CursorMoved` autocmd.
- On cursor move: if the cursor changed ROW, immediately clear any rendered
  bulb; column motion inside the rendered row keeps the bulb (no blink).
  Then after a debounce request code actions for the cursor position from
  all supporting clients. If any client returns a non-empty result, render
  the bulb on that line — the render replaces the extmark in one step, so
  same-row refreshes never flicker.
- The bulb renders as an extmark sign (`sign_text`), optionally also as
  end-of-line virtual text. No legacy `sign_define`/`sign_place`.
- Clears on: row change (instantly, pre-debounce), empty results,
  `InsertEnter`, `BufLeave`, and final `LspDetach`.
- Tear down per-buffer autocmds only when the **last** supporting client
  detaches; clear the namespace on that teardown too.

## Config (defaults)

```lua
require("lightbulb").setup {
    icon = "💡",            -- extmark sign_text: max 2 display cells; validate
    hl = "LightBulbSign",    -- defined with default = true, linked to DiagnosticSignHint
    sign = true,             -- render as sign_text extmark
    virtual_text = false,    -- additionally render icon as eol virt_text
    priority = 40,           -- extmark priority
    debounce = 100,          -- ms; lspsaga's 10ms is uselessly low
    ignore = { clients = {}, ft = {} },
}
```

Also expose `require("lightbulb").enable()` / `.disable()` (disable clears
all state everywhere). No user command.

## Files

```
pack/dev/start/lightbulb/
  plugin/lightbulb.lua
  lua/lightbulb/init.lua
  test/
```

## Implementation notes (verified on nvim 0.12.2)

- **Request**: manual fan-out over `client:request()` to the non-ignored
  supporting clients, aggregated `buf_request_all`-style: the handler fires
  **once** with `table<client_id, {err, result}>` after every targeted
  client responded; reduce over it: bulb iff any entry has `result` with
  `#result > 0` (entries with `err` count as no actions). The one-shot
  aggregate is deliberate — per-client handlers reproduce lspsaga's
  last-writer-wins bug where a slower empty response wipes a legitimate
  bulb. `vim.lsp.buf_request_all` itself is not usable: it has no
  per-client filter, so ignored clients would still receive request
  traffic (violating the ignore contract).
- **Params must be per-client**: pass `params_fn = function(client, bufnr)`
  returning `vim.lsp.util.make_range_params(0, client.offset_encoding)` plus
  `context`. `make_range_params` without an encoding warns and falls back to
  a deprecated helper — always pass the client's encoding.
- **Context diagnostics**:
  `context = { diagnostics = vim.lsp.diagnostic.from(vim.diagnostic.get(bufnr, { lnum = row })), triggerKind = vim.lsp.protocol.CodeActionTriggerKind.Automatic }`.
  `vim.lsp.diagnostic.from` maps `lnum -> line` with **no** offset (both
  0-based). lspsaga hand-converts with a `+1` — that is an off-by-one bug;
  do not copy it.
- **Gating**: only request when
  `#vim.lsp.get_clients({ bufnr = bufnr, method = "textDocument/codeAction" }) > 0`
  — with zero supporting clients `buf_request_all`'s handler never fires.
  Use `client:supports_method("textDocument/codeAction", bufnr)` at attach.
- **Staleness**: keep the `cancel` function returned by `buf_request_all` in
  per-buffer state; call it before each new request. In the handler, bail
  unless (a) the buffer is still current and (b) the cursor row still equals
  the captured row. lspsaga checks only (a) and renders stale bulbs.
- **Debounce**: one module-level `vim.uv.new_timer()`; `timer:stop()` then
  `timer:start(debounce, 0, cb)`. uv callbacks run off the main loop — wrap
  the body in `vim.schedule`.
- **Render**: `nvim_buf_set_extmark(buf, ns, row, 0, { sign_text = icon,
  sign_hl_group = hl, priority = priority })`; virtual text via
  `virt_text = {{ icon, hl }}, virt_text_pos = "eol"`. Clear with
  `nvim_buf_clear_namespace(buf, ns, 0, -1)`. `pcall` the placement or clamp
  `row < nvim_buf_line_count(buf)` — the buffer can shrink while the request
  is in flight ("Invalid 'line': out of range" is real).
- **sign_text limit**: max 2 display cells; single-cell icons get padded;
  3+ cells is a hard error. Validate the configured icon in `setup`.
- **Attach guard**: `LspAttach` fires once per client per buffer — guard
  per-buffer autocmd registration (check whether the per-buffer augroup
  already exists) so a second client doesn't duplicate autocmds.
- **Detach**: on `LspDetach`, count remaining attached clients supporting
  codeAction excluding `args.data.client_id`; only when zero remove the
  per-buffer augroup **and** clear the namespace. lspsaga tears down on the
  first detach and leaves the rendered bulb behind — both wrong.
- **Indexing**: `nvim_win_get_cursor` row is 1-based; extmark rows,
  `vim.Diagnostic.lnum`, and LSP lines are 0-based. Exactly one `-1`.

## Acceptance criteria

- [ ] Bulb appears on a line with an available code action, disappears when
      moving to a line without one — with one and with two clients attached.
- [ ] Two clients, one returning actions and one returning `{}`: bulb shows
      regardless of response order (no last-writer-wins).
- [ ] Rapid cursor movement issues at most one request per pause
      (debounce works; verify via counting mock server).
- [ ] Stale response for a line the cursor already left never renders.
- [ ] `InsertEnter` and `BufLeave` clear the bulb.
- [ ] Detaching one of two supporting clients keeps the bulb working;
      detaching the last clears everything and removes autocmds.
- [ ] Buffer shrinking during an in-flight request never raises.
- [ ] Ignored client/filetype never arms autocmds or sends requests.

## Tests

Follow the brief's test plan: pure tests for the results-map reduction and
per-client params (encoding plumbed through: multibyte line gives different
`character` for utf-8 vs utf-16); in-process mock LSP servers
(`vim.lsp.start { cmd = function(dispatchers) ... end }`) for the two-client,
debounce-count, stale-response, empty-result-clears, detach-lifecycle, and
config-matrix (sign/virt_text extmark details) cases.

## Post-merge follow-ups (not this work item)

- Optional `LightBulbSign` override in `lua/macchiato/init.lua`.
