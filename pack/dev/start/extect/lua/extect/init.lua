-- extect: extend selection — one key grows the visual selection to the
-- next meaningful enclosing region, candidates merged from treesitter,
-- LSP selectionRange, and synthesized virtual steps.
-- See work-items/08-extect.md.

local M = {}

local defaults = {
    providers = {
        treesitter = true,
        lsp = true,
        virtual = true,
    },
    lsp = { timeout_ms = 150 },
}

M.config = vim.deepcopy(defaults)

local configured = false
local wired = false

function M.is_configured()
    return configured
end

local function line_at(buf, row)
    return vim.api.nvim_buf_get_lines(buf, row, row + 1, true)[1]
end

-- The current selection as a range; normal mode is a zero-width range at
-- the cursor. Blockwise visual degrades to its start/end bounds.
local function current_selection(buf)
    local mode = vim.api.nvim_get_mode().mode:sub(1, 1)
    if mode ~= "v" and mode ~= "V" and mode ~= "\22" then
        local pos = vim.api.nvim_win_get_cursor(0)
        return { pos[1] - 1, pos[2], pos[1] - 1, pos[2] }
    end
    local p1 = vim.fn.getpos("v")
    local p2 = vim.fn.getpos(".")
    local a = { p1[2] - 1, p1[3] - 1 }
    local b = { p2[2] - 1, p2[3] - 1 }
    if a[1] > b[1] or (a[1] == b[1] and a[2] > b[2]) then
        a, b = b, a
    end
    local last = line_at(buf, b[1])
    if mode == "V" then
        return { a[1], 0, b[1], #last }
    end
    local ec = #last
    if #last > 0 and b[2] < #last then
        -- end-exclusive col past the (possibly multibyte) char under b
        local next_char = vim.fn.charidx(last, b[2]) + 1
        local nb = vim.fn.byteidx(last, next_char)
        ec = nb == -1 and #last or nb
    end
    return { a[1], math.min(a[2], #line_at(buf, a[1])), b[1], ec }
end

-- Charwise-select a normalized range; assumes 'selection' is inclusive.
local function set_selection(buf, r)
    local mode = vim.api.nvim_get_mode().mode:sub(1, 1)
    local esc = vim.api.nvim_replace_termcodes("<Esc>", true, false, true)
    if mode == "v" or mode == "V" or mode == "\22" then
        vim.api.nvim_feedkeys(esc, "nx", false)
    end
    local last = line_at(buf, r[3])
    local end_col = 0
    if #last > 0 then
        local ci = vim.fn.charidx(last, math.min(r[4] - 1, #last - 1))
        end_col = vim.fn.byteidx(last, ci)
    end
    vim.api.nvim_win_set_cursor(0, { r[1] + 1, r[2] })
    vim.api.nvim_feedkeys("v", "nx", false)
    vim.api.nvim_win_set_cursor(0, { r[3] + 1, end_col })
end

function M.expand()
    local buf = vim.api.nvim_get_current_buf()
    local range = require("extect.range")
    local nlines = vim.api.nvim_buf_line_count(buf)
    local function linelen(row)
        return #line_at(buf, row)
    end
    local sel = range.normalize(current_selection(buf), nlines, linelen)
    if not sel then
        return
    end

    local raw = {}
    if M.config.providers.treesitter then
        vim.list_extend(raw, require("extect.ts").candidates(buf, sel))
    end
    if M.config.providers.virtual then
        vim.list_extend(raw, require("extect.virtual").candidates(buf, sel))
    end
    if M.config.providers.lsp then
        vim.list_extend(raw, require("extect.lsp").candidates(buf, sel, M.config.lsp.timeout_ms))
    end

    local candidates = {}
    for _, r in ipairs(raw) do
        local n = range.normalize(r, nlines, linelen)
        if n and not range.is_empty(n) then
            candidates[#candidates + 1] = n
        end
    end
    local function offset(row, col)
        return vim.api.nvim_buf_get_offset(buf, row) + col
    end
    local target = range.pick(candidates, sel, offset)
    if target then
        set_selection(buf, target)
    end
end

local function wire()
    if wired then
        return
    end
    wired = true
    vim.keymap.set({ "n", "x" }, "<Plug>(ExtectExpand)", function()
        require("extect").expand()
    end, { desc = "Extend selection to the next enclosing region" })
end

-- The entry file calls this; it must not clobber an earlier user setup()
-- (config plugin/ files source before package plugin files).
function M.ensure_defaults()
    if configured then
        return
    end
    wire()
end

function M.setup(opts)
    M.config = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts or {})
    configured = true
    wire()
end

return M
