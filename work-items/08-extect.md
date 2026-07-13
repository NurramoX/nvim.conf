# 08 — extect

**Ext**end sel**ect**ion: IntelliJ's `Ctrl+W` rebuilt natively — one key grows
the visual selection to the next meaningful enclosing region. Candidates come
from **three merged sources**: treesitter node ascent (injection-aware), LSP
`textDocument/selectionRange` (gopls and yaml-language-server both serve it),
and synthesized "virtual" steps that make it feel IntelliJ-faithful rather
than tree-literal (word under cursor, string content without quotes, argument
list without parens, whole line). Per-language extras for **go** and **yaml**.
Expand only — no shrink (agreed). Shared rules: see [README.md](README.md).

## Behavior

### The press

- `require("extect").expand()` — works from normal mode (nothing selected)
  and charwise/linewise visual mode. Exposed as `<Plug>(ExtectExpand)` in
  `n` and `x`; the real key (`<C-Space>`) is added on main post-merge.
- **Stateless algorithm** (no history, no cursor-moved bookkeeping):
  1. Read the current selection as a range (normal mode = zero-width range
     at the cursor).
  2. Collect candidate ranges from every enabled provider.
  3. Keep candidates that **strictly contain** the current selection.
  4. Select the **smallest** survivor (byte-length via buffer offsets;
     ties break to the earlier start — equal size plus equal start is the
     same range, so the winner is unique and duplicates across providers
     are harmless).
  5. Set the charwise visual selection to it.
- No candidate (already at whole-buffer, empty buffer) → silent no-op.
- Statelessness is what makes "no shrink" safe: there is no stale session
  to corrupt; every press re-derives from what is actually selected.

### Providers

- **treesitter** — smallest named node containing the selection
  (`ignore_injections = false`), then the parent chain. When the chain tops
  out at an injected tree's root, re-query the host tree
  (`ignore_injections = true`) and keep climbing — yaml inside helm
  templates expands through the injection boundary for free.
- **lsp** — `textDocument/selectionRange` at the selection start, one
  request per client that advertises `selectionRangeProvider`, **sync**
  with `lsp.timeout_ms` (default 150) so the press stays a press; results
  cached per `(buf, changedtick, position)` so re-pressing from the same
  spot never re-asks. Ranges converted with the client's
  `offset_encoding` (`vim.str_byteindex`). No client / timeout / error →
  provider contributes nothing, silently.
- **virtual** — the IntelliJ feel:
  - *word*: `\k`-run under the cursor (first press from normal mode
    selects the word, not a one-char node).
  - *line*: the current line, whitespace-trimmed — slots into the ladder
    wherever containment allows (trimmed rather than full so it nests
    inside indentation-sensitive parents like yaml block-scalar content).
  - *interior*: for any node whose first and last children are both
    anonymous tokens (quotes, parens, brackets, braces, `if`/`end`
    pairs...), the whitespace-trimmed span between them. One generic rule
    yields: string content without quotes → string with quotes; args
    without parens → call; table/block contents → whole construct.
- **lang extras** (`lua/extect/lang/<lang>.lua`, resolved by parser
  language, pcall-required so unknown languages cost nothing):
  - *go*: a declaration node (`function_declaration`,
    `method_declaration`, `type_declaration`, `const_declaration`,
    `var_declaration`) also emits the union with its contiguous preceding
    `comment` siblings — the step that selects a func **with its doc
    comment**.
  - *yaml*: `block_scalar` also emits its interior (content lines without
    the `|`/`>` indicator line). Structural steps (scalar → pair →
    sibling block → parent pair → document) come from plain ascent — the
    grammar's same-range wrapper noise (`flow_node`/`block_node`) is
    harmless because strict growth skips same-range steps.

### Selection mechanics

- Ranges are `{ sr, sc, er, ec }`: 0-indexed rows, byte cols,
  end-exclusive (treesitter convention); LSP and mark positions are
  converted at the edges, multibyte-safe (`charidx`/`byteidx` round-trip
  for the inclusive end col).
- Setting the selection: leave visual if in it (`normal! <Esc>`), cursor
  to start, `normal! v`, cursor to inclusive end. Assumes
  `selection=inclusive` (this config's value; `exclusive` is out of
  scope).
- Visual mode is read via `getpos("v")`/`getpos(".")` inside the mapping —
  no `<Esc>`-in-lhs tricks, works with the cursor at either end.

## Config (defaults)

````lua
require("extect").setup {
    providers = {
        treesitter = true,
        lsp = true,
        virtual = true,     -- word / line / interior steps
    },
    lsp = { timeout_ms = 150 },
}
````

## Files

```
pack/dev/start/extect/
  plugin/extect.lua        -- entry: load guard, defaults, <Plug> mapping
  lua/extect/init.lua      -- config, setup, expand(): read/collect/pick/set
  lua/extect/range.lua     -- pure range algebra: contains, size, dedupe, pick
  lua/extect/ts.lua        -- node ascent, injection hop, interior synthesis, lang dispatch
  lua/extect/lsp.lua       -- selectionRange request + pure chain→ranges conversion
  lua/extect/virtual.lua   -- word + line steps (pure core on line text)
  lua/extect/lang/go.lua   -- decl + doc-comment union
  lua/extect/lang/yaml.lua -- block-scalar interior
  lua/extect/health.lua    -- :checkhealth extect
  test/                    -- headless specs + runner
```

## Implementation notes (verified on nvim 0.12.4)

- `vim.lsp.buf.selection_range()` exists in 0.12 but drives its own
  expand/shrink stack keyed on its own state; extect needs raw ranges to
  merge with other providers, so it speaks the protocol itself
  (`client:request_sync`) and keeps the picking logic in one place.
- `positions` in the selectionRange params is a **list**; the response is a
  list of linked `{ range, parent }` chains — one chain per position.
  Conversion to byte ranges is a pure function (`lsp.chain_to_ranges`)
  taking the chain, the line-getter, and the offset encoding — fully
  testable without a server.
- `parser:named_node_for_range` + `node:parent()` walk; a zero-width range
  at the cursor is valid input. `parser:parse(true)` before querying so
  injected trees exist.
- The interior rule checks `child:named()` on first/last children and
  requires a non-empty span between them; trimming scans buffer text so
  `{ a, b }` steps to `a, b`, not ` a, b `.
- Word step uses `\k` (`iskeyword`) via `matchstrpos` on the line, anchored
  to contain the cursor byte — respects per-filetype keyword definitions.
- Byte-length comparison uses `nvim_buf_get_offset(buf, row) + col` so
  multi-line candidates order correctly without materializing text.
- Candidates are clamped to the buffer's last line/col before filtering —
  LSP servers occasionally return past-EOF ends.
- `<C-Space>` reaches the TUI as `<C-@>` (NUL) in most terminals; Neovim
  translates it, so mapping `<C-Space>` works in ghostty/kitty/tmux. Only
  the `<Plug>` mapping ships in the package (shared rules: no global
  keymaps); the suggested map is listed below for post-merge.

## Known limitations (accepted)

- No shrink. Overshot → `<Esc>` and start again.
- `selection=exclusive` unsupported (config uses `inclusive`).
- Blockwise visual (`<C-v>`) is treated as its bounding start/end range;
  expansion returns a charwise selection.
- The LSP provider blocks up to `timeout_ms` on the first press at a new
  position; a server that misses the window contributes nothing to that
  press (the sync request is cancelled on timeout, not banked).
- Language extras exist for go and yaml only; other languages get the
  generic ladder (which is already most of the value).

## Highlight groups

None. The plugin manipulates the visual selection; `Visual` already owns
its look.

## Acceptance criteria

- [ ] Normal mode, cursor on `repository` in `image.repository.tag` (go
      or yaml): first press selects the word; repeated presses climb
      strictly larger regions until the whole file; further presses no-op.
- [ ] Go: inside a string arg — `word → string content → "string" → args
      without parens → call(...) → statement → block → func body → func
      decl → func incl. doc comment → file`, each step strictly larger,
      no same-range stutters.
- [ ] YAML: inside a nested scalar value — `word → scalar → key: value
      pair → sibling block → parent pair → ... → document`, indentation
      structure respected; inside a `|` block scalar, content lines come
      before the whole scalar.
- [ ] With gopls attached, LSP-only semantic ranges appear in the ladder;
      with no LSP at all, the ladder still works (treesitter + virtual).
- [ ] Works from linewise visual (`V` then press → next enclosing
      structure).
- [ ] Multibyte text (`"héllo wörld"`) expands without col drift.
- [ ] Load smoke: `require("extect")` + `setup {}` headless; `<Plug>`
      mapping exists in `n` and `x`.

## Tests

Pure (in-process `-l`, no parsers needed): range algebra (contains /
strict-contains matrix, size ordering across lines, dedupe, pick with
incomparable overlapping candidates, none-containing → nil); word/line
step extraction on fixture lines (mid-word, on punctuation, multibyte);
`lsp.chain_to_ranges` on a fake chain (UTF-16 encoding with multibyte
fixture, past-EOF clamp); config merge.

Ladder (bundled `lua` parser — always runs): drive `expand()` repeatedly
in a scratch buffer of lua source, assert each selection via
`vim.fn.getregion`; covers word-first, string interior via the generic
rule, injection-less ascent, whole-file terminal no-op.

Parser-gated (prepend `~/.local/share/nvim/site` to rtp, skip with a
notice when `go`/`yaml` grammars are absent): the go ladder incl.
doc-comment union; the yaml ladder incl. block-scalar interior and
multi-doc document step. LSP disabled in every spec (house rule).

## Post-merge follow-ups (not this work item)

- `plugin/keymaps.lua`:
  `vim.keymap.set({ "n", "x" }, "<C-Space>", "<Plug>(ExtectExpand)", { desc = "Extend selection" })`
- Optional later: shrink with history (would end statelessness — decide
  deliberately), sub-word/camelHump steps, lang extras for lua/markdown.
