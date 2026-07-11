-- vim.ui.select backed by telescope, so everything using the native
-- selector (vim.lsp.buf.code_action, hierarchy pickers, ...) gets a fuzzy
-- picker. Telescope removed its lsp_code_actions builtin in favor of
-- exactly this override (:h telescope.changelog-1866); collecting,
-- resolving and executing the chosen action stays fully native.

local fallback = vim.ui.select

vim.ui.select = function(items, opts, on_choice)
  -- LSP handlers can run in fast-event context where UI is off-limits
  if vim.in_fast_event() then
    vim.schedule(function()
      vim.ui.select(items, opts, on_choice)
    end)
    return
  end
  local ok, pickers = pcall(require, "telescope.pickers")
  if not ok then
    return fallback(items, opts, on_choice)
  end
  local finders = require("telescope.finders")
  local conf = require("telescope.config").values
  local actions = require("telescope.actions")
  local action_state = require("telescope.actions.state")
  local themes = require("telescope.themes")

  opts = opts or {}
  items = items or {}
  if #items == 0 then
    on_choice(nil, nil)
    return
  end

  local format = opts.format_item or tostring
  local results = {}
  for idx, item in ipairs(items) do
    results[idx] = { item = item, idx = idx, text = tostring(format(item)) }
  end

  -- code actions read best in a small picker anchored at the cursor
  local theme = opts.kind == "codeaction" and themes.get_cursor or themes.get_dropdown
  local title = (opts.prompt or "Select"):gsub("%s*:?%s*$", "")

  local done = false
  local function finish(entry)
    if done then
      return
    end
    done = true
    if entry ~= nil then
      on_choice(entry.value.item, entry.value.idx)
    else
      on_choice(nil, nil)
    end
  end

  pickers
    .new(theme({ layout_config = { height = math.min(#items + 4, 15) } }), {
      prompt_title = title,
      finder = finders.new_table({
        results = results,
        entry_maker = function(entry)
          return { value = entry, display = entry.text, ordinal = entry.text }
        end,
      }),
      sorter = conf.generic_sorter({}),
      attach_mappings = function(prompt_bufnr)
        local choice
        actions.select_default:replace(function()
          choice = action_state.get_selected_entry()
          actions.close(prompt_bufnr)
        end)
        -- every close path funnels through here exactly once: <CR> after
        -- capturing the choice, <Esc>/<C-c> with none (the cancel contract:
        -- on_choice(nil, nil))
        actions.close:enhance({
          post = function()
            finish(choice)
          end,
        })
        return true
      end,
    })
    :find()
end
