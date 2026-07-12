# Neovim Config

<!--toc:start-->

- [Neovim Config](#neovim-config)
  - [Directory Convention](#directory-convention)
  - [Colorscheme](#colorscheme)
  - [Style](#style)

<!--toc:end-->

Personal Neovim configuration using `vim.pack` (built-in plugin manager, not lazy.nvim/packer).

## Directory Convention

- `init.lua` — Super general: loader, leader key, globals, colorscheme. Runs first.
- `plugin/` — Vim-specific config that auto-sources on startup: options, keymaps, autocommands, diagnostics, plugin declarations.
- `after/` — Plugin-specific config that runs after plugins load (e.g. treesitter setup).
- `lua/` — Modules loaded via `require()`. Not auto-sourced.
- `colors/` — Colorscheme entry points for `:colorscheme <name>`.

When adding new config, follow this convention:

- General vim settings (options, keymaps, autocmds) go in `plugin/`.
- Plugin-specific configuration goes in `after/`.
- Reusable modules go in `lua/`.
- Never put plugin config in `plugin/` — that's for vim-native stuff only.

## Colorscheme

Custom colorscheme based on Catppuccin Macchiato in `lua/macchiato/init.lua` with transparent background. Loaded via `colors/macchiato.lua`. Palette and color utilities (`darken`, `lighten`, `blend`) are exported from the module.

## Style

- Prefer `vim.o` / `vim.opt` / `vim.keymap.set` / `vim.api` over `vim.cmd`.
- Avoid `vim.cmd` when a Lua API exists.
- Use double quotes for strings.
- Spaces, not tabs. 4-space default.
