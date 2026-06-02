# blink.cmp + blink.lib — Changelog & Config Audit
_blink.cmp: pin 0593548 → 56507d0 (3 commits). blink.lib: pin f29d8ba → 41bc119 (7 commits). As of 2026-05-28._

## Verdict
Both bumps are safe — no breaking changes affect this config, and every key the user
sets is still valid with the same spelling. The blink.cmp jump (3 commits) is essentially a
refactor of internal config-schema plumbing plus a loongarch64 build target; nothing
user-facing changed. The blink.lib jump (7 commits) adds the `native.managed` module and
`types.catchall()`/`types.table()` rewrite that blink.cmp's HEAD now depends on, so if you
bump blink.cmp to 56507d0 you **must** bump blink.lib to a rev that includes `types.catchall()`
(commit 5f398c5a or later, i.e. 41bc119). No config edits are required either way.

## blink.cmp — commits since pin (0593548..56507d0)
Pin `0593548e` itself is `fix(cmdline): handle findfunc completions separately from empty types`
(already included at the pin). The 3 newer commits:

- `ada8af06` **feat: use `types.catchall()`** — rewrites `lua/blink/cmp/config/keymap.lua` to
  build the keymap schema with the new `config.types.catchall(...)` helper instead of the old
  `{ {preset=...}, config.types.table(...) }` pair. Pure internal refactor; the accepted keymap
  shape (`preset` + `<key> = {commands}|false`) is unchanged. **This is the commit that requires
  the matching blink.lib bump** — `types.catchall()` only exists in blink.lib ≥ 5f398c5a.
- `0194153e` **ci: add loongarch64 build on linux (#2549)** — adds loongarch64 prebuilt-binary
  targets to the release workflow. CI/release-only; no effect on macOS/aarch64.
- `56507d0` **flake.lock: Update** — bumps nixpkgs and the pinned `blink.lib` rev in `flake.lock`
  to `41bc119`. Nix-users only; irrelevant for a `vim.pack` install.

No breaking changes. (Note: `2ef3db11` "fix(signature): disable dy default" is dated 2026-05-11,
which is *before* the 2026-05-26 pin, so signature-help being off-by-default is already the
state at the pin — not a new change. The user opts in via `signature.enabled = true`.)

## blink.lib — commits since pin (f29d8ba..41bc119)
blink.lib provides the shared config-schema/validation engine (`blink.lib.config`), the native
library build/download/load machinery (`blink.lib.native`), and the async `task` primitive that
blink.cmp depends on. The bump matters only because blink.cmp HEAD now calls `types.catchall()`.

- `f29d8bac` **feat(nix): refactor and some minor improvements (#16)** — this is the pin itself.
- `220979f3` **feat(native): add support for loongarch64 (#22)** — adds loongarch64 triples to
  `native/platform.lua` and `download/system.lua`. New arch only; no behavior change elsewhere.
- `5f398c5a` **feat(config): `.snapshot()`, `types.catchall()`, `types.table()`** — the key
  commit. Adds `config.types.catchall(schema, key_type, value_type)` (marks a schema as accepting
  arbitrary extra keys — used by keymap), rewrites `types.table(shape)` to a simpler shape-only
  validator (signature changed from `(struct, key_type, value_type)`), adds a top-level
  `config:snapshot()` method, and removes the old unused `new_enable` helper. **API change inside
  blink.lib**, but it is paired with the blink.cmp commit that consumes it; no user config touches
  these.
- `f558fdaa` **fix(native): stderr tracking** — accumulates real stderr so build/download error
  messages show the actual failure instead of an empty string. Quality-of-life for build failures.
- `c4d9bcf5` **feat(task): add `pwait()`** — adds `task:pwait(timeout)` = `pcall`-wrapped `wait`;
  also drops the custom 20ms poll interval from `task:wait`. Used by the new `managed` module's
  recommended `build = function() require('blink.x').build():pwait(60000) end` pattern.
- `dc86b1e2` **fix(native): resolve() return type** — `native.resolve()` is now annotated/handled
  as returning `string?` (may be nil when the library isn't found). Correctness/typing fix.
- `4250c22a` / `41bc1199` **feat(native): add `managed` module** (+ docs example) — adds
  `blink.lib.native.managed`, an opinionated `new{...}:build()/:download()/:library_available()`
  wrapper that `blink.*` plugins use to build/fetch their Rust libs. Additive; opt-in.

## CHANGELOG highlights
blink.cmp uses release-please; `CHANGELOG.md` newest entry is **1.10.0 (2026-03-14)** — note this
predates the pin, so the post-pin commits above are not yet in a tagged release. Notable recent
releases:

- **1.10.0 (2026-03-14)** — "the final 1.x release before 2.0." Fuzzy matching now builds on
  **stable Rust** (frizbee 0.8.2, `upgrade to frizbee 0.8.2, drop nightly rust requirement`
  #2406 / 9ecf2c7) — relevant if you ever switch `fuzzy.implementation` away from `"lua"`, since
  the Rust matcher no longer needs nightly. Added OpenBSD/FreeBSD aarch64 and arm64 Windows
  prebuilt targets. `'formatoptions'` no longer breaks auto-insert.
- **1.9.1 (2026-02-04)** — flake.lock hotfix for the frizbee nix build.
- **1.9.0 (2025-11-14)** — `force` accept option; cmdline `v:lua` custom completion; richer
  keymap descriptions.
- **1.8.0 (2025-11-14)** — frizbee 0.6.0 (~2x faster), reduced macro overhead, fuzzy `sorts`
  may now be a function.

No `BREAKING CHANGE` notes appear in the recent (1.8.0–1.10.0) entries. _(Unverified: entries
older than 1.8.0 not reviewed.)_

## Config audit (key-by-key)
Schema source: `lua/blink/cmp/config/*` at HEAD (56507d0).

```lua
require("blink.cmp").setup({
  keymap = { preset = "super-tab" },
  snippets = { preset = "luasnip" },
  sources = { default = { "lsp", "snippets", "path" } },
  fuzzy = { implementation = "lua" },
  signature = { enabled = true },
  completion = {
    documentation = { auto_show = true, auto_show_delay_ms = 200 },
    ghost_text = { enabled = false },
  },
})
```

- `keymap.preset = "super-tab"` — ✅ **valid**. `keymap.lua:168`
  `presets = { 'default', 'cmdline', 'super-tab', 'enter', 'none', 'inherit' }`. The schema now
  uses `config.types.catchall(...)` (keymap.lua:209) but `preset` is still the field name and
  `"super-tab"` is in the enum.
- `snippets.preset = "luasnip"` — ✅ **valid**, and your structure is the current one. `snippets.lua:25-28`
  defines `preset` with enum `{ 'default', 'luasnip', 'mini_snippets', 'vsnip' }`, default
  `'default'`. `snippets = { preset = "luasnip" }` is correct (there is no other "newer" structure).
- `sources.default = { "lsp", "snippets", "path" }` — ✅ **valid**. `sources.lua:63` field `default`
  accepts `string[] | function`. Note the **default value** is `{ 'lsp', 'path', 'snippets', 'buffer' }`
  — you intentionally drop `buffer` and reorder; both fine. (Order only affects tie-break display
  order, not scoring.)
- `fuzzy.implementation = "lua"` — ✅ **valid value, but not the recommended default.** `fuzzy.lua:8-22`:
  enum is `{ 'prefer_rust_with_warning', 'prefer_rust', 'rust', 'lua' }`, default is
  **`'prefer_rust_with_warning'`** (the "Recommended" value per the annotation). `"lua"` = "Always
  use the Lua implementation" — fully supported, pure-Lua, **no Rust download/build at all**, which
  is the trade-off you've chosen (slightly slower matching; also note `max_typos`, `frecency`, and
  `proximity` "do not apply when using the Lua implementation" per fuzzy.lua:3-6). If you ever want
  the faster matcher with zero hassle, `"prefer_rust_with_warning"` falls back to Lua when the
  prebuilt `.so`/`.dylib` isn't present. As of 1.10.0 the Rust matcher builds on stable Rust.
  **Keep `"lua"` if you want to avoid any native binary.**
- `signature.enabled = true` — ✅ **valid**. `signature.lua:31` `enabled = { false, 'boolean' }`
  (default `false`), so you are correctly opting in. Signature help is **still effectively
  experimental**: the schema is littered with `(v2.0, ...)` / `TODO` markers (signature.lua:26-27,
  `treesitter_highlighting` and `show_documentation` slated to change defaults in v2.0). It works,
  but expect the surrounding options to shift at the 2.0 release.
- `completion.documentation.auto_show = true` — ✅ **valid**, spelling correct.
  `completion/documentation.lua:34` `auto_show = { true, 'boolean' }` (default already `true`).
- `completion.documentation.auto_show_delay_ms = 200` — ✅ **valid**, spelling correct (this lives
  in `completion/documentation.lua:35`, **not** the `completion/menu.lua` one). Default is `500`;
  you set `200`. Confirmed there is no rename — the key is `auto_show_delay_ms`.
- `completion.ghost_text.enabled = false` — ✅ **valid**, spelling correct.
  `completion/ghost_text.lua:11` `enabled = { false, { 'boolean', 'function' } }` (default already
  `false`, so this line is a no-op but harmless; the field also accepts a function now).

## Recommended changes
**None needed.** Every key is valid and correctly spelled at HEAD; no renamed/removed keys touch
this config. Concrete actions:

1. Safe to bump the pins together: blink.cmp `0593548 → 56507d0` **and** blink.lib
   `f29d8ba → 41bc119`. Do not bump blink.cmp past `ada8af06` without also bumping blink.lib to a
   rev containing `types.catchall()` (≥ `5f398c5a`), or keymap config validation will error.
2. Optional cleanup (not required): `completion.ghost_text = { enabled = false }` already matches
   the default and can be dropped; `completion.documentation.auto_show = true` also matches the
   default. Leaving them in is harmless and self-documenting.
3. Optional, only if you want faster fuzzy matching later: change
   `fuzzy.implementation = "lua"` → `"prefer_rust_with_warning"` (downloads/builds a native lib,
   falls back to Lua if unavailable). Keep `"lua"` to stay binary-free.
