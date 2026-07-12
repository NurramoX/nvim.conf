# 06 — surround

<!--toc:start-->

- [06 — surround](#06-surround)
  - [Behavior](#behavior)
    - [Actions](#actions)
    - [Surrounding vocabulary](#surrounding-vocabulary)
    - [Search](#search)
    - [Feedback](#feedback)
  - [Config (defaults)](#config-defaults)
  - [Files](#files)
  - [Implementation notes (grounded in `mini.nvim@lua/mini/surround.lua`)](#implementation-notes-grounded-in-mininvimluaminisurroundlua)
  - [Known limitations (accepted)](#known-limitations-accepted)
  - [Highlight groups](#highlight-groups)
  - [Acceptance criteria](#acceptance-criteria)
  - [Tests](#tests)
  - [Post-merge follow-ups (not this work item)](#post-merge-follow-ups-not-this-work-item)

<!--toc:end-->

Surround, reimplemented from first principles: mini.surround's pattern-spec engine and dot-repeat cache, driven by **vim-surround's keys** (`ys` / `yss` / visual `S` / `ds` / `cs`) instead of mini's `sa`/`sd`/`sr`. Every action is a real operator (`operatorfunc` + `g@`), so dot-repeat and `[count]` work with zero external dependencies — no `repeat.vim`. Shared rules: see [README.md](README.md).

## Behavior

### Actions

Three actions, nothing else (mini's `sf`/`sF` find, `sh` highlight, `sn` update-n-lines are deliberately **not** ported).

| Action | Keys | What it does |
| --- | --- | --- |
| Add | `ys{motion}{char}`, `yss{char}`, visual `S{char}` | wrap the motion / current line / selection with `{char}` |
| Delete | `ds{char}` | strip the surrounding of type `{char}` |
| Change | `cs{target}{repl}` | replace surrounding `{target}` with `{repl}` |

- `ys{motion}{char}` wraps the text object / motion (`ysiw)`, `ysi(}`, `ys$"`).
- `yss{char}` wraps the current line from first non-blank to end of line (indent excluded), matching vim-surround.
- Visual `S{char}` wraps the current selection (charwise, linewise, blockwise).
- `[count]` **repeats the surrounding parts**: `2ysiw)` → `((word))`; count in the motion still counts the text object (`ys2iw)`).
- Every action **except visual `S`** is dot-repeatable (see the cache mechanism in Implementation notes). Visual add is intentionally not repeatable, matching mini — a visual selection has no meaning to replay.

### Surrounding vocabulary

The `{char}` after the action. Each identifier resolves to a spec `{ input = <patterns>, output = {left,right} | prompt-fn }` — `input` is what `ds` / `cs`-target locate, `output` is what `ys` / `S` / `cs`-replacement insert.

- **Brackets** `(` `)` `[` `]` `{` `}` `<` `>` — **open pads, close is tight**: `ys iw (` → `( word )`, `ys iw )` → `(word)`. Delete/change of an open bracket strips the inner padding (the input's inner-position captures sit _inside_ the `%s*`, so surrounding whitespace is part of the deleted parts).
- **Quotes** `"` `'` `` ` `` — literal, no padding.
- **`b`** (input-only alias) — any bracket (`()`/`[]`/`{}`); output falls back to `()`. **`q`** (input-only alias) — any quote; output falls back to `"`.
- **`t`** tag — input matches `<name …>…</name>` (open tag with a back-reference to the close); output prompts **"Tag"** and emits `<tag attrs>` / `</tag>`.
- **`f`** function call — input matches `name(...)` (`[%w_.]+` + balanced `()`); output prompts **"Function name"** and emits `name(` / `)`.
- **`?`** interactive — prompts **"Left surrounding"** and **"Right surrounding"** for arbitrary multi-char delimiters (e.g. `<!-- ` / ` -->`), for both input (find) and output (add).
- **Any other punctuation** `c` — literal `c` … `c` on both sides.

### Search

`ds` / `cs` find the target with `find_surrounding` over a ±`n_lines` neighborhood (default 20), `search_method = "cover_or_next"`: prefer the pair **covering** the cursor, else the **nearest match forward**. `[count]` selects the Nth match (`2ds)`). Nothing within the neighborhood → no-op (with a message unless `silent`).

### Feedback

Each successful **add/change** briefly **flashes** the resulting left+right parts for `highlight.duration` ms (default 150) via a dedicated extmark namespace and the `SurroundFlash` group. Delete has nothing to flash (the surrounding is gone). The clearing timer is stopped and closed on every path.

## Config (defaults)

```lua
require("surround").setup {
    n_lines = 20,
    -- cover | cover_or_next | cover_or_prev | cover_or_nearest
    search_method = "cover_or_next",
    highlight = { enable = true, duration = 150 },
    silent = false,
}
```

The vocabulary is **fixed** — no runtime `custom_surroundings` DSL. To add or change a surrounding, edit `lua/surround/spec.lua`. Config merges via `vim.tbl_deep_extend("force", defaults, opts)` and validates `search_method` against the allowed set.

## Files

```
pack/dev/start/surround/
  plugin/surround.lua      -- entry: load guard, default setup
  lua/surround/init.lua    -- setup, <Plug> maps, augroup, hl defaults
  lua/surround/config.lua  -- defaults, merge, search_method validation
  lua/surround/actions.lua -- operator install + add/delete/change bodies, dot-repeat cache, region edits, flash
  lua/surround/spec.lua    -- vocabulary table + char->spec resolution (t/f/? prompts)
  lua/surround/search.lua  -- find: neighborhood scan, cover_or_next, inner-position capture
  test/                    -- headless specs + run.sh
```

## Implementation notes (grounded in `mini.nvim@lua/mini/surround.lua`)

- **Every action is an operator.** The normal-mode map is an **expr map** that sets `vim.o.operatorfunc = "v:lua.require'surround.actions'.<task>"` (or a registered `v:lua` entry), resets the dot-repeat cache, and returns `<Cmd>redraw<CR>g@` for **add** (waits for a motion) or `<Cmd>redraw<CR>g@ ` for **delete/change** — the trailing space is a dummy motion so `g@` fires immediately without a motion. The `<Cmd>redraw<CR>` prefix resets `v:count1` so `[count]ys[count]{motion}` composes.
- **Dot-repeat is the cache, and the cache is trivial.** `get_spec(kind, use_cache)` returns `cache[kind]` if present, else reads the identifier via `getcharstr`, resolves the spec (**resolving `t`/`f`/`?` prompt callables to concrete `{left,right}` strings**), and caches it. `.` re-invokes the operatorfunc **directly** — the expr map (the only thing that clears the cache) never re-runs — so the resolved strings replay with no re-prompt. `cs{target}{repl}` caches both an `input` and an `output` spec. Visual add passes `use_cache = false` and clears the cache (no replay).
- **Pattern-spec shape** (ported from mini): `input = { <outer patterns>, <inner-position pattern> }`. The outer pattern(s) (`%b()`, `<(%w-)…</%1>`, an array for `b`/`q`) find the span; the inner pattern's `()` position-captures mark where the left part ends and the right part begins. `^.().*().$` = tight; `^.%s*().-()%s*.$` = strip surrounding whitespace (open brackets). Any-other- char default is `pesc(c) .. "().-()" .. pesc(c)`.
- **Edits go right-to-left.** Replace/clear the right part _before_ the left so earlier byte columns stay valid. Delete = replace both parts with `{}`. Cursor lands just after the (new) left part.
- **Byte-consistent throughout** — Lua string patterns and `nvim_buf_set_text` are both byte-oriented, and cursor cols are 0-based bytes, so no char-index conversion is needed (simpler than `pairs`, which had to inspect the typed neighborhood charwise). Multi-line targets join lines with `\n` for matching, then map match offsets back to `{row, byte-col}`.
- **Prompts** — the identifier is one `vim.fn.getcharstr()`; `t`/`f`/`?` names use `vim.fn.input()` (own prompt label). All resolved before caching.
- **Keys are `<Plug>`-only.** The plugin installs `<Plug>(surround-add)` (operator, normal), `<Plug>(surround-add-line)` (`yss`), `<Plug>(surround-visual)` (xmap), `<Plug>(surround-delete)`, `<Plug>(surround-change)`. No global keys from `setup()` — the real `ys`/`yss`/`S`/`ds`/`cs` binds live in `plugin/keymaps.lua` on `main` (post-merge follow-up), exactly like `pairs`' gesture keys.
- **Disable switches** — `vim.g.surround_disable` / `vim.b.surround_disable` make every action a no-op (the expr map returns `<Esc>` to cancel the pending dummy motion).
- **Cleanup** — one augroup (`surround`), one flash namespace; the flash timer is `:stop()`+`:close()`d on fire and on `BufWipeout`/`VimLeavePre`.

## Known limitations (accepted)

- **`timeoutlen` tax**: mapping `ys`/`yss`/`ds`/`cs` means `y`/`d`/`c` wait `timeoutlen` for a possible `s`. Inherent to the vim-surround key scheme.
- **Visual `S` shadows** the native linewise-change `S` — the deliberate vim-surround trade.
- **Nested same-name tags**: the tag input pattern (`<(%w-)…</%1>`) is a Lua pattern and cannot balance recursion, so `dst` on `<div><div>x</div></div>` matches the wrong close tag. Inherited from mini ("issues are inevitable").
- **Visual add is not dot-repeatable** (by design).

## Highlight groups

- `SurroundFlash` (`default = true`, links to `IncSearch`) — the operate flash. Overridable from `lua/macchiato/init.lua` post-merge.

## Acceptance criteria

- [ ] `ysiw)` → `(word)`; `ysiw(` → `( word )`; same tight/padded split for `[]`, `{}`, `<>`. `yss)` wraps the current line sans indent. Visual `S)` wraps the selection.
- [ ] `ds)` deletes the covering pair; with the cursor before the pair on the same line (within `n_lines`), `cover_or_next` still finds it. `2ds)` takes the second. Open-bracket delete strips padding (`( x )` → `x`).
- [ ] `cs)]` → `[word]`; `cs)}` tight, `cs){` padded; `cs"'` swaps quotes.
- [ ] Dot-repeat: `.` after `ds)`, `cs)]`, `ysiw)` repeats correctly. `.` after `cst<div>` reuses `div` (no re-prompt); `.` after `ysiwf`+`print` reuses `print`; `.` after `ysiw?`+`<!-- `/` -->` reuses both.
- [ ] `[count]` reps the parts: `2ysiw)` → `((word))`.
- [ ] `b` deletes/changes any bracket; `q` any quote.
- [ ] `t`: `ysiwt`+`em` → `<em>word</em>`; `dst` strips a tag; `cst`+`span` renames. `f`: `dsf` strips `func(...)`; `ysiwf`+`print` → `print(word)`.
- [ ] `?`: `ysiw?`+`<!-- `/` -->` → `<!-- word -->`; `ds?`+the same finds it.
- [ ] `silent = true` suppresses the "nothing found" message; the flash respects `highlight.enable`.
- [ ] `vim.b.surround_disable = true` makes every action a literal no-op.
- [ ] No `<Plug>` map is installed as a global key; no leaked timers, autocmds, or extmarks (flash namespace empty after the duration; timer closed).

## Tests

Pure (in-process `-l`): each vocabulary entry matched against fixture lines (bracket/quote/tag/function/`?`/default), inner-position capture (padded vs tight), `cover_or_next` selection over a synthetic ±`n_lines` neighborhood with `[count]`, output-spec resolution with **injected** prompt input (so `t`/`f`/`?` run headless), config merge + `search_method` validation.

Behavioral (RPC child `nvim --headless --clean --listen`, driven with `nvim_input` so expr maps, operators, and dot-repeat run exactly as live — `pairs`' `rpc_spec.lua` pattern): the full acceptance list, with the dot-repeat and prompted-input-replay cases asserted after a `.`, macro record/replay of an `ys`/`cs` sequence, and `SurroundFlash` extmark lifecycle via `nvim_buf_get_extmarks` between the operate and the timer expiry.

## Post-merge follow-ups (not this work item)

- `plugin/keymaps.lua` on `main`: `vim.keymap.set("n", "ys", "<Plug>(surround-add)")`, `vim.keymap.set("n", "yss", "<Plug>(surround-add-line)")`, `vim.keymap.set("x", "S", "<Plug>(surround-visual)")`, `vim.keymap.set("n", "ds", "<Plug>(surround-delete)")`, `vim.keymap.set("n", "cs", "<Plug>(surround-change)")` — and decide whether the `timeoutlen` wait on `y`/`d`/`c` is acceptable or wants tuning.
- `lua/macchiato/init.lua`: style `SurroundFlash`.
