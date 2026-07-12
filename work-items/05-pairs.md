# 05 — pairs

Autopairs, reimplemented from first principles: mini.pairs' expr-mapping-pure engine (returned keys act as typed — dot-repeat and macros survive) plus the feature no Neovim plugin has: **extmark tracking of every auto-inserted closer** (the VSCode/Zed model). Typing `)` only skips a closer _we_ inserted; `<BS>` only deletes both halves of a pair _we_ created. Shared rules: see [README.md](README.md).

## Behavior

### Core pairing (insert mode only)

- Typing the last char of an opener whose text matches before the cursor inserts the closer and leaves the cursor between them (`<C-g>U<Left>` moves — never raw arrows, which split undo and poison dot-repeat). The closer gets an extmark; that mark is the _only_ authority for typeover and pair-deletion. Marks are session-scoped by design: a reloaded buffer has plain text, never skippable closers.
- Typing a closer whose marked instance starts exactly at the cursor steps over it (whole closer, atomic — `|` + `]]` + `]` typed steps past both chars) and consumes the mark. An unmarked closer is never stepped over: the keystroke inserts literally. Strict, no exceptions.
- Multi-char pairs are first-class: a pair is `{ open, close }` strings of any length. Longest open wins. When a longer open completes on top of its own shorter pair's fresh state (`` `|` `` marked, third `` ` `` typed), the pair **upgrades** in place: ` ``` `…` ``` ` with the cursor inside and the multi-char closer marked as one unit.
- Symmetric pairs (quotes) resolve in order: upgrade → typeover → open.

### Gates (suppress auto-close; the keystroke still inserts its char)

- **Escape guard** (all pairs): an odd run of `\` before the cursor means literal. Counts the whole run, not one char (`\\(` pairs, `\(` doesn't).
- **Next-char whitelist** (all pairs): auto-close only when the char after the cursor is whitespace, EOL, or in the closer set (default Lua pattern `[;:,.=)%]}>]`-class). Typing an opener mid-text never guesses a wrap — that's what fastwrap/fastwarp are for. Per-pair `close_before` override.
- **Quote gates** (pairs flagged `quote = true`):
  - treesitter gate: no auto-pair when the node at the cursor is a string/comment (type matched by `string`/`comment` substring, walking ancestors). Cached incremental parser; silently skipped when no parser.
  - alpha guard: no auto-pair when the char on either side is a word char.
- **Bigfile valve**: over the line/byte limits, treesitter checks (quote gate + injection resolve) are skipped entirely; pairing itself stays on (it's O(1)).
- **Disable switches**: `vim.g.pairs_disable`, `vim.b.pairs_disable`, `buftype == "prompt"`, and `filetype == "TelescopePrompt"` all short- circuit every handler to the literal key.

### Deletion family — all four, one rule set

- `<BS>` / `<C-h>`: cursor exactly between open and _marked_ close → delete both (multi-char: the whole open and the whole close). Otherwise native. Un-expand check runs first (below).
- `<C-w>` / `<C-u>`: the plugin computes the wipe region itself and emits exact `<BS>`/`<Del>` counts. Marked closers at the cursor whose openers fall inside the region are deleted with it — no orphans. `<C-w>` region: optional trailing blanks, then a keyword run or non-blank punct run (native-equivalent for the common cases). `<C-u>` region: back to first non-blank, or to column 0 if already inside the indent.

### `<CR>` expansion and un-expand

- `<CR>` between an opener and its closer (marked or not — expansion is never destructive) opens an indented block, cursor inside, via `<CR><C-o>O` with mini's hard-won guards: `eventignore` around the `<C-o>` hop (InsertLeave/InsertEnter/TextChanged/ModeChanged storms) and `lazyredraw` anti-flicker, both restored via schedule with a nested-call cache guard. Quotes don't expand; the markdown fence does (`cr = true`).
- **Un-expand** (novel): `<BS>` on the still-empty middle line of a block _we_ expanded collapses it back to `open|close`. Tracked by a pair of extmarks per expansion; the record only fires while the block is exactly one whitespace-only line between the recorded open/close lines. Hand-authored blank lines are never collapsed.

### Gestures (all `<Plug>`, wired on main after merge)

- `<Plug>(pairs-fastwarp)` — drag the nearest closer (marked preferred) on the line rightward over one unit: spaces, then a bracket group / quoted string / punct-prefixed word run. Repeat to extend. Swallows the key when there's nothing to warp. Single-line.
- `<Plug>(pairs-fastwarp-back)` — the inverse; never crosses the cursor.
- `<Plug>(pairs-jump-out)` — cursor jumps past the nearest closer at/after the cursor, marked or not (the deliberate escape valve that keeps strict typeover honest). Searches up to 50 lines ahead. Repeatable.
- `<Plug>(pairs-fastwrap)` — hint-key placement: scans the rest of the line for landing sites (after word ends, plus EOL), overlays home-row hints, greys the scanned span, `getchar()`, then either moves the pending marked closer to the site or inserts the closer of the nearest unmatched opener before the cursor (marked). `<Esc>`/unknown key aborts clean. Gestures edit via `nvim_buf_set_text` (they're not typed content; dot-repeat purity doesn't apply) and maintain marks directly.

### blink.cmp adoption

- blink's `auto_brackets` (on by default) inserts unmarked closers after accepting function completions. On `User BlinkCmpAccept` (verified: blink fires it, scheduled, from its accept event emitter) the plugin checks — immediately, next tick, and once ~120ms later for blink's async semantic-token phase — whether the cursor sits between a matching 1-char bracket pair with an unmarked closer, and adopts it (marks it). The window is tight and the check exact, so pre-existing text is adopted only in the case where blink itself moved the cursor into existing brackets — which wants identical behavior anyway.

## Config (defaults)

````lua
require("pairs").setup {
    pairs = {
        { "(", ")" },
        { "[", "]" },
        { "{", "}" },
        { '"', '"', quote = true },
        { "'", "'", quote = true },
        { "`", "`", quote = true },
        { "```", "```", ft = { "markdown" }, cr = true },
        { "[[", "]]", ft = { "lua" } },
    },
    -- next-char whitelist; matched against the char after the cursor,
    -- EOL always passes. Per-pair override: close_before on the pair.
    close_before = "[%s;:,.=)%]}>]",
    bigfile = { lines = 5000, bytes = 1024 * 1024 },
    adopt_blink = true,
    expand_cr = true,     -- <CR> block expansion + un-expand
    deletion = true,      -- <BS>/<C-h>/<C-w>/<C-u> pair-awareness
}
````

Per-pair keys: `open`, `close` (positional), `quote` (alpha guard + ts gate + no `<CR>` expansion), `cr` (override expansion participation), `ft` / `nft` (filetype allow/deny lists), `close_before` (whitelist override). A pair entry set to `false` in an override drops that default.

Filetype resolution is **injection-aware**: when any active pair carries `ft`/`nft` and the buffer has a parser, the language comes from `parser:language_for_range()` at the cursor (a lua fence inside markdown gets lua's `[[ ]]`, not markdown's fence pair), falling back to `vim.bo.filetype`. Skipped under the bigfile valve.

## Files

```
pack/dev/start/pairs/
  plugin/pairs.lua        -- entry: load guard, default setup
  lua/pairs/init.lua      -- config, setup, mapping install, augroup
  lua/pairs/engine.lua    -- expr handlers: open/close/bs/cr/cw/cu
  lua/pairs/marks.lua     -- extmark layer: expectations, queries, adoption
  lua/pairs/gates.lua     -- whitelist/alpha/escape/ts/bigfile/ft-resolve
  lua/pairs/gestures.lua  -- fastwarp/back/jump-out/fastwrap
  test/                   -- headless specs + run.sh
```

## Implementation notes (verified against nvim 0.12.2 / installed blink)

- **Everything typed is an expr mapping returning keys.** Buffer text is never mutated from Lua on the typing path. `<C-g>U<Left>`/`<Right>` for in-insert cursor motion. Termcodes precomputed once at module load.
- **Marks**: one namespace per concern — closers in `pairs`, un-expand records in `pairs.records`, fastwrap UI in `pairs.fastwrap` (closer queries prune unknown ids in their namespace, so concerns must not share one). A closer mark is a _range_ extmark over the closer text: `right_gravity = true` (typing at the closer's start col pushes the whole mark right — it stays glued to the closer), `end_right_gravity = false` (typing after the closer doesn't grow it), `invalidate = true` (deleting the closer text invalidates the mark — a stale point mark on surviving text would make typeover skip the wrong char). Closer string length lives in a per-buffer side table keyed by mark id, pruned on `BufWipeout`, lazily when invalid, and swept on `InsertLeave`.
- **Mark placement timing**: an expr callback runs before its keys are processed, so the closer position doesn't exist yet, and gravity can't express "land on the char I'm about to insert". The engine therefore registers an _expectation_ (buf, predicted row/col, closer, and a snapshot of the rest of the line) consumed from `InsertCharPre` / `TextChangedI` / `InsertLeavePre` / a scheduled tick. Verification needs text **and** tail: the closer at the predicted position plus the line tail equal to the snapshot — text alone false-matches pre-existing identical chars mid-emission (the `))` case), and the tail can't match until the emitted closer has actually shifted the old text right. Additionally, `closer_at` eagerly _promotes_ a met expectation to a real extmark the moment any consumer verifies it — without this, the `<CR>` of a single `{<CR>` batch splits the line before any hook fires and the prediction goes permanently stale. Expectations expire after 6 checks or `InsertLeave`. This stays correct under macro replay, where `vim.schedule` positions would be stale (keys batch-process before scheduled callbacks run).
- **Multibyte-safe from the start**: neighborhood via `strcharpart` over a `charcol()`-indexed line; `<Left>`/`<Del>` counts are `strchars(close)`; extmark cols are bytes — convert with `vim.str_byteindex`. mini measured the charwise cost at ~0.2µs/keystroke; there is no fast path worth the byte-index bugs.
- **Treesitter**: `pcall(vim.treesitter.get_parser)` (nvim caches it); the parse must be _ranged_ (`parser:parse({row,0,row,#line})`) — a bare `parse()` never creates injected child trees, so injection resolution would silently depend on the highlighter having parsed first. Node at cursor-left via `vim.treesitter.get_node({ pos = { row, col-1 }, ignore_injections = false })`; walk ancestors matching `string|comment` in `node:type()`. Language at cursor: `parser:language_for_range({r,c,r,c}):lang()`, normalized through an alias table (`markdown_inline`→`markdown`, `luadoc`→`lua`) — inline markdown text resolves to `markdown_inline`, which would otherwise deactivate the fence pair in its home filetype. Everything behind the bigfile valve; first-parse lag on huge files is the classic autopairs complaint (ultimate-autopair #112).
- **`<C-o>` in `<CR>` expansion**: wrap in `eventignore=InsertLeave,InsertLeavePre,InsertEnter,TextChanged,ModeChanged`
  - `lazyredraw`, restored `vim.schedule`-wrapped with a cache guard so nested invocations in one feedkeys batch don't clobber the saved value (mini's exact fix for its #626/#839 lag storms). Note: our own `TextChangedI` expectation consumer is unaffected — the closer mark already exists before `<CR>` is possible, and range extmarks travel with the closer to its new line.
- **Un-expand** runs through a `<Cmd>`-call return from the `<BS>` expr map (a `<Cmd>` mapping may edit the buffer mid-insert; the expr return itself may not). It joins the three lines via `nvim_buf_set_text` and re-places the cursor after the opener.
- **Undo breakpoints**: deliberately not emitting `<C-g>u` before pair insertion — mini-parity; one insert session stays one undo block.
- **Mapping install politeness**: every mechanism key (`(`/`)`/`[`/`]`/ `{`/`}`/`"`/`'`/`` ` ``/`<BS>`/`<C-h>`/`<C-w>`/`<C-u>`/`<CR>`) is only mapped when no _user_ mapping exists — Nvim 0.12 ships default insert-mode maps for `<C-w>`/`<C-u>` (`:h i_CTRL-W-default`, `desc = ":help i_CTRL-W-default"`), which a bare `maparg() ~= ""` check would mistake for user maps, silently disabling both handlers everywhere. blink's buffer-local `<CR>`/`<Tab>` sit above our globals and chain back through its `fallback`, so completion-accept always wins and pairing fires otherwise. `<Plug>` maps are installed unconditionally.
- **Replace mode**: all handlers pass through untouched in `R`/`Rv` (insert-mode maps are live there; emitted multi-key sequences would overwrite neighbors). Symmetric pairs in the `<C-w>`/`<C-u>` orphan budget count by parity (`occurrences % 2`), since open-minus-close is identically zero for quotes.
- **blink adoption**: `User BlinkCmpAccept` autocmd (pattern verified in `blink.cmp/lua/blink/cmp/completion/list.lua:80` and its event emitter — fired via `nvim_exec_autocmds`, scheduled, `data` without `items`). No `require` into blink internals; absent blink, the autocmd never fires.
- **Contract exception (documented here per README)**: the mechanism keys above are the plugin's engine — installing them from `setup()` is this work item's agreed exception to the no-keymaps rule. Gesture triggers stay `<Plug>`-only until wired on main.

## Known limitations (accepted)

- Insert-mode abbreviations don't expand when the abbreviation-ending key is a mapped pair char (`(`, quotes, …): the noremap expr mapping consumes the trigger. Inherent to expr-mapping autopairs; this config defines no abbreviations.
- Marks are session-scoped by design: after a buffer reload, existing closers are plain text (never skippable) until re-typed.

## Highlight groups

- `PairsFastwrapHint` (`default = true`, links to `IncSearch`) — hint chars.
- `PairsFastwrapShadow` (`default = true`, links to `Comment`) — the greyed scanned span. Both overridable from `lua/macchiato/init.lua` post-merge.

## Acceptance criteria

- [ ] `(` at EOL → `(|)` with marked closer; `)` steps over it; the same `)` typed again (now unmarked text behind cursor) inserts literally.
- [ ] Paste `(foo)` into a buffer, put cursor before `)`, type `)` → `(foo)|)` (strict: pasted closers are never stolen).
- [ ] `(` typed with a word after the cursor inserts only `(` (whitelist); before `)`, whitespace, EOL it pairs.
- [ ] `\(` inserts literally; `\\(` pairs.
- [ ] In a lua buffer: `"` inside a string or comment inserts literally (treesitter gate); `'` directly after a word char inserts literally (alpha guard); both pair normally in code.
- [ ] `<BS>` between a marked pair deletes both; between unmarked `()` deletes only the `(`. `<C-h>` identical.
- [ ] `({[|]})` all marked: `<C-w>` wipes the three openers _and_ the three closers. `<C-u>` from mid-line likewise leaves no orphans.
- [ ] `{<CR>` → indented block, cursor inside; `<BS>` on the still-empty middle line collapses back to `{|}`; typing text first, or a hand-made blank line, never collapses.
- [ ] markdown: ` ``` ` upgrades from the backtick pair state to a fenced pair; `<CR>` inside opens the fence block. lua: `[[` upgrades from `[|]` to `[[|]]`; `<BS>` deletes all four. Neither multi-char pair fires in the other filetype; a lua fence inside markdown resolves to lua's pairs (injection).
- [ ] Typeover of a multi-char closer steps over the whole closer.
- [ ] Macro: record `qa` typing `(x)` in insert, replay `@a` — buffer gains exactly `(x)` twice, no doubled closers (expr purity + expectation timing under batch replay).
- [ ] Dot-repeat: `ci(` + typed pair content repeats correctly with `.`.
- [ ] blink accept of a function completion (simulated via `nvim_exec_autocmds User BlinkCmpAccept` + bracket insertion): closer becomes marked — `)` steps over, `<BS>` deletes both.
- [ ] Fastwarp drags a closer over word/punct/bracket-group units and swallows the key at line end; back-warp reverses and stops at the cursor; jump-out lands after the nearest closer, marked or not, across lines; fastwrap places/moves the closer at a hinted site and aborts clean on `<Esc>`.
- [ ] `vim.b.pairs_disable = true`, prompt buffers, and `TelescopePrompt` make every key literal.
- [ ] No mapping is installed over a pre-existing user insert-mode map for the same lhs.
- [ ] No leaked extmarks/autocmds: side tables empty after `BufWipeout`; marks invalidated by deletion are pruned on next query.

## Tests

Pure (in-process `-l`): gate matrix (whitelist/alpha/escape incl. backslash runs and multibyte neighbors), `<C-w>`/`<C-u>` region + orphan computation against fixture lines with synthetic mark tables, fastwarp unit scanner (word/punct/group/quote units, line-end), fastwrap site scanner, config merge/validation, longest-open matching and upgrade detection.

Behavioral (RPC child `nvim --headless --clean --listen`, driven with `nvim_input` so expr maps, `TextChangedI`, and macros run exactly as live — beacon's `trigger_spec.lua` pattern): the full acceptance list above, plus mark-lifecycle assertions via `nvim_buf_get_extmarks` between keystrokes. Treesitter cases use the lua parser (bundled with nvim — available under `--clean`). blink adoption simulated with `nvim_exec_autocmds` + `nvim_buf_set_text` bracket insertion.

## Post-merge follow-ups (not this work item)

- `plugin/keymaps.lua` on main: `vim.keymap.set("i", "<C-l>", "<Plug>(pairs-fastwarp)")`, `vim.keymap.set("i", "<C-S-l>", "<Plug>(pairs-fastwarp-back)")`, `vim.keymap.set("i", "<C-j>", "<Plug>(pairs-jump-out)")`, `vim.keymap.set("i", "<C-s>", "<Plug>(pairs-fastwrap)")` — verify Ghostty delivers `<C-S-l>` (Kitty keyboard protocol); pick a fallback key if not.
- `lua/macchiato/init.lua`: style `PairsFastwrapHint` / `PairsFastwrapShadow`.
- Optional later: lenient-fallback flag for unmarked typeover if strict ever chafes.
