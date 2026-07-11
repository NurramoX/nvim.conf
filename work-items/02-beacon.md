# 02 — beacon

Flash a brief fading highlight on the cursor line after a big jump, so the
eye finds the cursor. Inspired by lspsaga's beacon; standalone and
event-driven (lspsaga's is only called internally by its other modules).
Shared rules: see [README.md](README.md).

## Behavior

- A single `CursorMoved` autocmd with a per-window last-position cache:
  flash when `|line - last_line| > min_jump` within the same buffer.
  A buffer change in the window resets the cache **without** flashing.
  First event in a window only seeds the cache.
- The flash: a 1-line, non-focusable, borderless float over the landing
  line, `winhl = "NormalFloat:BeaconFlash"`, faded out by ramping
  `winblend` on a uv timer, then closed. Roughly 840ms at defaults.
- Only one flash at a time: starting a new flash cancels the previous one
  (close window, stop+close timer).
- `require("beacon").flash(win?)` exposed for manual triggering.
- Known accepted behavior: `<C-d>`/`<C-u>` produce deltas ≈ half the window
  height and will flash when that exceeds `min_jump`; that's fine — they are
  jumps. `<C-e>`/`zz` only fire `WinScrolled`, so pure scrolls never flash.
  API-driven jumps (`nvim_win_set_cursor`, hence `vim.lsp.buf.definition`,
  diagnostic jumps) fire `CursorMoved` on the next tick and are covered.

## Config (defaults)

```lua
require("beacon").setup {
    min_jump = 10,     -- line delta that counts as a jump
    frequency = 7,     -- winblend increment per tick
    interval = 60,     -- ms per tick
}
```

`setup` validates its opts and rejects degenerate fade values (`frequency
< 1`, `interval < 1`, negative or fractional numbers): `frequency <= 0`
makes the fade non-terminating and `interval = 0` turns the uv timer into
a one-shot — both leak the float and the timer. A rejected setup leaves
the previous config untouched.

Highlight group: `BeaconFlash`, defined with `default = true` and
`bg = "#c43963"` (the group must define a bg — the flash IS the float's
background; a fg-only group renders nothing). A `ColorScheme` autocmd
re-applies the default: `:colorscheme` wipes user groups, and a bg-less
group would make every later flash invisible; `default = true` still lets
user/colorscheme overrides win.

## Files

```
pack/dev/start/beacon/
  plugin/beacon.lua
  lua/beacon/init.lua
  test/
```

## Implementation notes (verified on nvim 0.12.2)

- **Float**: `nvim_open_win(buf, false, { relative = "win", win = winid,
  bufpos = { row0, 0 }, row = 0, col = 0, height = 1, width = w,
  anchor = "NW", focusable = false, noautocmd = true, border = "none",
  style = "minimal" })`. `bufpos` is {0-indexed line, 0-indexed **byte**
  col}. **`row = 0, col = 0` must be explicit** — omitted, they default to
  row=1 and the flash lands one line below the text.
- **Width**: `vim.fn.strdisplaywidth(line)` (byte length `#line` overhangs on
  multibyte text), clamped to `nvim_win_get_width(win)`, floor of 1 —
  `width = 0` is a hard error in `nvim_open_win`, and unlike lspsaga we still
  flash on empty lines (width 1).
- **Buffer**: `nvim_create_buf(false, true)` then `vim.bo[buf].bufhidden =
  "wipe"` — scratch buffers default to `bufhidden = "hide"`, so without this
  every flash leaks a hidden buffer.
- **winblend**: set `vim.wo[float].winblend = 0` explicitly after opening —
  floats inherit the current window's value, and a user winblend would
  shorten or kill the fade. Ramp by `frequency` per tick, close at 100.
  Values outside 0–100 are silently clamped by nvim.
- **Timer discipline** (fixes a real lspsaga leak): timer callback must be
  `vim.schedule_wrap`ped (`nvim_win_close`/option access raise E5560 in fast
  event context). In the callback: if the float is no longer valid, **stop
  and close the timer too** — lspsaga only returns, leaving the timer firing
  every 60ms forever if something closed the float externally. Guard
  `timer:close()` with `not timer:is_closing()` (double-close raises).
- **State**: module-level `{ win, timer }` handle for the active flash;
  cancel it before starting a new one. Per-window cache: Lua table keyed by
  winid holding `{ line, buf }`, entries dropped on `WinClosed` — which
  also sweeps entries for dead winids, since WinClosed does not fire for
  windows closed inside another non-nested autocmd.
- **Float buffer marker**: `filetype = "beacon"` on the scratch buffer, as
  a hook for tests and statusline exclusions.
- **Anchor window closing mid-fade is safe**: a `relative="win"` float
  outlives its anchor window; the validity check covers the float itself.
- **Transparent background note**: the user's colorscheme has `Normal` bg
  NONE; winblend then fades toward pure black rendered as opaque cells, and
  transparency pops back on close. On a dark translucent terminal this reads
  fine — accepted. (Alternative for later: ramp the hl bg via `nvim_set_hl`
  per tick instead of winblend.)
- **Indexing traps**: `nvim_win_get_cursor` → {1-based row, 0-based byte
  col}; `bufpos` wants the 0-based row: `{ row - 1, 0 }`. lspsaga itself
  mixes these up in one call site; convert deliberately, once.

## Acceptance criteria

- [ ] `100G` / `<C-o>` / search `n` across > `min_jump` lines flashes;
      `j` does not; first move in a fresh window does not.
- [ ] Switching buffers in a window does not flash (cache reset).
- [ ] `nvim_win_set_cursor`-driven jumps flash (next-tick `CursorMoved`).
- [ ] Flash on an empty line works (width 1, no error).
- [ ] Two rapid flashes: exactly one active float; first timer closed.
- [ ] Float closed externally mid-fade: timer stops and closes (leak
      regression test — this fails against lspsaga's logic).
- [ ] Fade completes and the float closes itself (~1s at defaults).
- [ ] Multibyte lines: flash width uses display cells, no overhang.

## Tests

Pure: width computation ("", "abc", multibyte with expected display width,
empty-line policy 1), big-jump predicate truth table (nil cache,
buffer-change reset), config validation rejections. Headless e2e via
`nvim -l`: flash() then wait for self-close and assert timer
`is_closing()` plus a fade-duration window (~840ms at defaults — this
covers the fade math; no standalone tick-count helper); external-close
leak regression; overlap cancellation; empty-line no-error; ColorScheme
re-applying the default highlight. Trigger e2e via the RPC pattern
from the research brief (`nvim --headless --listen` driven by `nvim_input`)
for `100G` / `j` / `<C-o>` if practical; otherwise cover trigger logic
through the pure predicate + `nvim_exec_autocmds`.

## Post-merge follow-ups (not this work item)

- Optional `BeaconFlash` override in `lua/macchiato/init.lua` (palette pink,
  or a `blend()`-based ramp).
