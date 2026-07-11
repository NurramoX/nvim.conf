# 04 — peek

Peek definition: show the definition location in a floating window — the
**real** buffer, editable — instead of jumping. Keys inside the float close
it or convert it into a real jump. Inspired by lspsaga's `peek_definition`;
reimplemented minimally (single peek, no stacking). Shared rules: see
[README.md](README.md).

## Behavior

- `require("peek").definition()` and `.type_definition()`
  (`textDocument/definition` / `textDocument/typeDefinition`), plus a
  `:Peek [definition|type]` user command (default `definition`).
- Request all supporting clients; on completion take the **first non-empty
  result deterministically** (iterate client ids sorted). Use only the first
  location. No attached client supporting the method → INFO notify. No
  result → `vim.notify` "no definition found" (INFO). Errors → notify WARN
  with the error message (don't swallow `err` like lspsaga). If the user
  left the origin window while the request was in flight, drop the
  response silently.
- One peek at a time: invoking while a peek float is open focuses the
  existing float instead of opening another. A new invocation cancels any
  in-flight request (keep the `cancel` from `buf_request_all`; never a
  permanent "pending" wedge — lspsaga's pending flag bricks peek if a server
  never replies).
- Float: `relative = "cursor"`, width/height = fractions of the current
  window (floors of 20×3 so tiny windows still get a usable float), height
  clamped to free space above/below with anchor flip, rounded border,
  title = path relative to cwd (fallback: absolute), `title_pos =
  "center"`, entered (`enter = true`). Shows the actual file buffer:
  edits, `:w`, LSP all work inside. `style = "minimal"`, then re-apply
  `number`/`relativenumber` window-locally from the **origin window's
  local values** (not the globals) plus `cursorline` for orientation.
- Cursor in the float lands on `targetSelectionRange` (or `range`) start.
- Keys (buffer-local, normal mode, on the target buffer):
  `q` close, `<C-o>` edit (jump in origin window), `<C-v>` vsplit,
  `<C-x>` split, `<C-t>` tabe. Jumps land on the float's **current** cursor
  position (scroll in the float → jump there).
- Never set `bufhidden = "wipe"` on the target buffer: force-closing a
  wiped modified buffer silently destroys edits (verified). If we `bufload`ed
  it fresh, it just stays loaded — same as a normal `gd` visit.

## Config (defaults)

```lua
require("peek").setup {
    width = 0.6,      -- fraction of current window
    height = 0.5,
    border = "rounded",
    title = true,
    keys = {
        quit = "q",
        edit = "<C-o>",
        vsplit = "<C-v>",
        split = "<C-x>",
        tabe = "<C-t>",
    },
}
```

## Files

```
pack/dev/start/peek/
  plugin/peek.lua
  lua/peek/init.lua
  test/
```

## Implementation notes (verified on nvim 0.12.2)

- **Request**: `vim.lsp.buf_request_all(bufnr, method, params_fn, handler)`
  — handler fires once with `table<client_id, {err, result, context}>`.
  `params_fn = function(client) return
  vim.lsp.util.make_position_params(0, client.offset_encoding) end`
  (per-client encoding; one shared params table is wrong for mixed
  encodings).
- **Normalization** (pure function, unit-tested): result may be a bare
  Location dict, `Location[]`, or `LocationLink[]`. `vim.islist` distinguishes
  (but `vim.islist({}) == true` — check emptiness first). Extract
  `uri = targetUri or uri`,
  `selection = targetSelectionRange or targetRange or range` — prefer the
  name token; `targetRange` is only a leniency fallback for links that
  omit the selection range, never preferred over it.
- **Buffer**: `bufnr = vim.uri_to_bufnr(uri)`; `vim.fn.bufload(bufnr)` if not
  loaded (fires BufReadPost etc. — fine). Don't touch `bufhidden`.
- **Cursor placement**: row `selection.start.line + 1`; byte col via
  `vim.str_byteindex(line_text, client.offset_encoding, selection.start.character, false)`
  (public replacement for lspsaga's private helper; use 0 when character is
  0). **Clamp/pcall**: out-of-range rows throw ("Invalid cursor line"), and
  do all fallible work **before** installing keymaps — lspsaga sets the
  cursor unguarded before its maps, stranding an orphan float with no quit
  key on stale ranges.
- **Keymap snapshot/restore — the critical part** (lspsaga silently destroys
  user maps): before setting each key, scan
  `nvim_buf_get_keymap(bufnr, "n")` for a colliding `lhs` and stash the whole
  dict. On every cleanup path delete our map and re-register the stash
  (`callback` comes back as a Lua ref, flags as 0/1 ints, Lua maps have
  `rhs = nil`). Round-trip is verified to work.
- **Same-buffer peek** (definition in the currently displayed buffer):
  buffer-local maps are live in the origin window too. Every key callback
  must check `nvim_get_current_win() == float_win`; if not, feed the key
  through unmapped (`nvim_feedkeys(vim.keycode(lhs), "n", false)`) — lspsaga
  nil-indexes and throws here.
- **Cleanup**: one idempotent `close()` reachable from every death path:
  quit key, each jump key, `WinClosed` (autocmd with
  `pattern = tostring(float_win), once = true` — `args.match` is the winid
  string), `BufWipeout` of the target. It restores snapshot maps, closes the
  window if still valid, clears state. No `eventignore` juggling.
- **Jump-out**: take the float's current cursor (already a byte position in
  the target buffer — no encoding round-trip needed), close, then create
  the target window: splits via `nvim_open_win(0, true, { split = dir })`
  with the direction honoring `splitright`/`splitbelow`; tabs via
  `vim.cmd.tabnew()` (no Lua API opens a tabpage). Land manually:
  `m'` jumplist mark, guarded tagstack push, `buflisted`,
  `nvim_win_set_buf`, cursor, `zv`. `vim.lsp.util.show_document` is NOT
  usable here despite looking perfect: its tagstack read of
  `expand("<cword>")` throws E348 when the pre-jump cursor sits on an empty
  line (always the case after `tabnew`). Set jumplist/tagstack **only at
  jump time** (lspsaga does it at response time, polluting the tagstack even
  when you just close the peek). Never round-trip through file names +
  `:edit` (breaks on `deno:`/`jdt://` URIs and spaces).
- **Geometry**: fractions of the current window; clamp height to the space
  between cursor and window top/bottom, flip anchor N/S like
  `make_floating_popup_options` does; overlong titles are clipped by nvim
  (no error).
- **Float options**: after opening, re-apply wanted options with
  `nvim_set_option_value(..., { scope = "local", win = float_win })`. Set
  nothing on the buffer — it's the user's real file.

## Acceptance criteria

- [ ] Peek opens on a definition in another file; cursor on the symbol;
      title shows the relative path; `q` closes and fully cleans up.
- [ ] All four jump keys land in the right window type at the float's
      cursor position, with a jumplist entry (`<C-o>` returns) and clean
      state (no floats, no leftover maps/autocmds).
- [ ] User's pre-existing buffer-local `q` mapping (string and Lua-callback
      variants) is intact after peek closes — on every close path,
      including `:q` in the float.
- [ ] Same-buffer peek: peek keys pressed in the ORIGIN window pass through
      (e.g. `q` still starts a macro recording) and nothing errors.
- [ ] Out-of-range server range: float still opens, cursor clamped, quit
      key works (orphan-float regression).
- [ ] Edits made in the float survive closing it (no silent data loss).
- [ ] No result → single INFO notification; server error → WARN.
- [ ] Second `peek.definition()` while open focuses the existing float.
- [ ] Hung server does not wedge future peeks.

## Tests

Pure: normalization matrix (nil, `{}`, bare Location, Location[],
LocationLink[], `vim.NIL`), byte-column conversion (utf-8 vs utf-16 around
multibyte), geometry clamp/anchor function. Integration (headless,
in-process mock server answering `initialize` + definition with a fixed
LocationLink into a temp file): open/close cleanup, keymap
snapshot/restore round-trip, same-buffer guard (invoke callbacks with
current win ≠ float), cursor clamping regression, jump-action matrix
(window/tab count deltas, final cursor, `getjumplist()`), WinClosed-path
cleanup via `nvim_win_close(win, false)`.

## Post-merge follow-ups (not this work item)

- Keymaps in `plugin/keymaps.lua` on main, e.g.
  `vim.keymap.set("n", "gp", require("peek").definition)` and
  `vim.keymap.set("n", "gP", require("peek").type_definition)`.
