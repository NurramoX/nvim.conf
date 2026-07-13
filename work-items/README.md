# Work Items: Native Plugins

Self-contained plugins reimplemented minimally against native Neovim 0.12
APIs (01–04 are LSP UI plugins inspired by lspsaga.nvim). One work item per
plugin; each is implemented on its own branch in its own worktree.

| Work item | Plugin | Branch | Worktree |
|---|---|---|---|
| [01-lightbulb.md](01-lightbulb.md) | `lightbulb` | `plugin/lightbulb` | `.worktrees/lightbulb` |
| [02-beacon.md](02-beacon.md) | `beacon` | `plugin/beacon` | `.worktrees/beacon` |
| [03-breadcrumbs.md](03-breadcrumbs.md) | `breadcrumbs` | `plugin/breadcrumbs` | `.worktrees/breadcrumbs` |
| [04-peek.md](04-peek.md) | `peek` | `plugin/peek` | `.worktrees/peek` |
| [05-pairs.md](05-pairs.md) | `pairs` | `plugin/pairs` | `.worktrees/pairs` |
| [06-surround.md](06-surround.md) | `surround` | `plugin/surround` | `.worktrees/surround` |
| [07-anchor.md](07-anchor.md) | `anchor` | `plugin/anchor` | `.worktrees/anchor` |
| [08-extect.md](08-extect.md) | `extect` | `plugin/extect` | `.worktrees/extect` |

Each branch adds only `pack/dev/start/<name>/**`, so all branches merge into
`main` without conflicts.

## Shared conventions (apply to every work item)

### Layout

Native package under the config dir — auto-loaded because `~/.config/nvim` is
on `packpath`. This keeps personal plugins separate from `vim.pack`-managed
remote plugins and from the config's own `plugin/` directory.

```
pack/dev/start/<name>/
  plugin/<name>.lua        -- entry: load guard, defaults, autocmds/commands
  lua/<name>/init.lua      -- implementation; split into more modules if it helps
  test/                    -- headless tests + runner
```

### Standalone rule

- No `require` across plugins, no external dependencies (no plenary, no
  devicons). Nerd-font glyphs are fine (`vim.g.have_nerd_font = true`).
- Code duplication between the four plugins is acceptable and expected.
  Do not build a shared util library.

### Target and style

- Target exactly Neovim 0.12.2. No compatibility shims for older versions.
- Double quotes, 4-space indent, spaces not tabs.
- `vim.o` / `vim.opt` / `vim.keymap.set` / `vim.api` over `vim.cmd`; never
  `vim.cmd` where a Lua API exists.
- Comments only for constraints the code can't express.

### Runtime contract

- The plugin entry (`plugin/<name>.lua`) guards with `vim.g.loaded_<name>`
  and enables the plugin with defaults — zero config required.
- `require("<name>").setup(opts)` merges user opts via
  `vim.tbl_deep_extend("force", defaults, opts)` and may be called before or
  after startup. The entry file must not clobber an earlier user `setup()`
  call (config `plugin/` files source before package plugin files): keep a
  module-level `configured` flag and only apply defaults if unset.
- One main `augroup` per plugin (`clear = true`) named after the plugin;
  plugin-prefixed per-buffer child augroups (`<plugin><bufnr>`) are fine
  when a buffer-scoped autocmd lifecycle needs them, provided each child
  group is deleted on its buffer's teardown path. One extmark `namespace`
  per concern, named after the plugin.
- Every `uv` timer is stopped and closed on all exit paths; every autocmd,
  extmark, and window the plugin creates has a cleanup path (LspDetach,
  BufWipeout, WinClosed as applicable).
- Highlight groups are defined with `default = true` and documented in the
  work item, so `lua/macchiato/init.lua` can override them later. Exception:
  an hl override passed explicitly to `setup()` must be applied without
  `default` — the entry file has already defined the group as a default by
  then, and a default link never overrides an existing group.
- No global keymaps. User commands yes; suggested global keymaps are listed
  in the work item and added to `plugin/keymaps.lua` on `main` after merge.
  Buffer-local keymaps inside plugin-owned UI are fine; buffer-local
  keymaps temporarily installed on a REAL user buffer are allowed only if
  colliding pre-existing maps are snapshotted and restored on every exit
  path.

### Testing

- Tests live in `test/` and run headless with no network and no real LSP
  server: `nvim --clean -l test/<file>_spec.lua` (exit code signals failure).
- Each test script prepends its plugin root to `runtimepath` itself.
- Favor pure-function tests over integration: feed fixture data (symbol
  trees, LSP responses) into extracted pure functions and assert on output.
  Mock LSP by calling response handlers directly with fake results.
- Minimum bar: a load smoke test (`require("<name>")` + `setup{}` succeeds
  headless) plus real assertions on the core logic of the plugin.

### Definition of done

- [ ] Plugin loads cleanly headless and in a normal session.
- [ ] All tests pass via the documented command.
- [ ] Acceptance criteria in the work item all satisfied.
- [ ] No leaked timers, autocmds, extmarks, or windows (each has a
      verified cleanup path).
- [ ] Committed on the plugin's branch with a descriptive message.
