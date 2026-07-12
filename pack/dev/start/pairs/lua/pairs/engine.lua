local config = require("pairs.config")
local gates = require("pairs.gates")
local marks = require("pairs.marks")

local M = {}

local function rt(s)
    return vim.api.nvim_replace_termcodes(s, true, false, true)
end

-- Termcodes once at load; expr handlers return these raw with
-- replace_keycodes = false, so literal pair chars are never re-interpreted.
-- <C-g>U keeps in-insert cursor motion out of the undo sequence and
-- dot-repeat.
local K = {
    left = rt("<C-g>U<Left>"),
    right = rt("<C-g>U<Right>"),
    bs = rt("<BS>"),
    del = rt("<Del>"),
    cw = rt("<C-w>"),
    cu = rt("<C-u>"),
    cr = rt("<CR>"),
    cr_expand = rt("<CR><C-o>O"),
    cmd_unexpand = rt("<Cmd>lua require('pairs.engine')._unexpand()<CR>"),
}

local function disabled()
    if vim.g.pairs_disable or vim.b.pairs_disable then
        return true
    end
    -- Insert-mode mappings are live in Replace mode too, where emitted
    -- multi-key sequences overwrite or restore neighbors instead of
    -- inserting/deleting.
    if vim.api.nvim_get_mode().mode:sub(1, 1) == "R" then
        return true
    end
    return vim.bo.buftype == "prompt" or vim.bo.filetype == "TelescopePrompt"
end

local function chars(s)
    return vim.fn.strchars(s)
end

-- Does `before-text .. key` end with pair.open?
local function open_completes(ctx, pair, key)
    local need = #pair.open - #key
    if need < 0 or pair.open:sub(-#key) ~= key then
        return false
    end
    return need == 0 or ctx.before:sub(-need) == pair.open:sub(1, need)
end

local function emit_open(ctx, pair, key)
    marks.expect_close(ctx.buf, ctx.row - 1, ctx.col + #key, pair.close, ctx.after)
    return key .. pair.close .. K.left:rep(chars(pair.close))
end

-- `[|]` + `[` -> `[[|]]`: the shorter pair's fresh closer is replaced by the
-- longer pair's, in place.
local function emit_upgrade(ctx, pair, key, old_close, handle)
    marks.consume(ctx.buf, handle)
    marks.expect_close(ctx.buf, ctx.row - 1, ctx.col + #key, pair.close,
        ctx.after:sub(#old_close + 1))
    return key .. K.del:rep(chars(old_close)) .. pair.close .. K.left:rep(chars(pair.close))
end

function M.on_key(key)
    if disabled() then
        return key
    end
    local ctx = gates.make_ctx()
    local row0 = ctx.row - 1
    local close, handle = marks.closer_at(ctx.buf, row0, ctx.col)

    local candidates = config.index.by_open_last[key] or {}
    if close then
        for _, pair in ipairs(candidates) do
            if #pair.open > 1 and pair.close ~= close
                and pair.close:sub(-#close) == close
                and open_completes(ctx, pair, key)
                and gates.pair_active(ctx, pair) then
                return emit_upgrade(ctx, pair, key, close, handle)
            end
        end
        if close:sub(1, #key) == key then
            marks.consume(ctx.buf, handle)
            return K.right:rep(chars(close))
        end
    end

    for _, pair in ipairs(candidates) do
        -- A fresh pair's own opener is not the head of a longer open:
        -- at marked `[[|]]`, a further `[` nests instead of re-matching
        -- `[[` through the existing text.
        local borrows_fresh_open = close and #pair.open > 1
            and ctx.before:sub(-#pair.open) == pair.open
        if not borrows_fresh_open
            and open_completes(ctx, pair, key)
            and gates.pair_active(ctx, pair)
            and gates.allow_open(ctx, pair) then
            return emit_open(ctx, pair, key)
        end
    end
    return key
end

-- Longest active pair wrapping the cursor: before ends with open, after
-- starts with close.
local function surrounding_pair(ctx, want_cr)
    local found
    for _, pair in ipairs(config.index.pairs) do
        if (not want_cr or pair.cr)
            and ctx.before:sub(-#pair.open) == pair.open
            and ctx.after:sub(1, #pair.close) == pair.close
            and (not found or #pair.open > #found.open)
            and gates.pair_active(ctx, pair) then
            found = pair
        end
    end
    return found
end

function M.bs()
    if disabled() then
        return K.bs
    end
    local ctx = gates.make_ctx()
    local row0 = ctx.row - 1
    if config.options.expand_cr and ctx.line:match("^%s*$")
        and marks.unexpand_candidate(ctx.buf, row0) then
        return K.cmd_unexpand
    end
    if not config.options.deletion then
        return K.bs
    end
    local close, handle = marks.closer_at(ctx.buf, row0, ctx.col)
    if close then
        local pair = surrounding_pair(ctx, false)
        if pair and pair.close == close then
            marks.consume(ctx.buf, handle)
            return K.bs:rep(chars(pair.open)) .. K.del:rep(chars(close))
        end
    end
    return K.bs
end

local kw_re = vim.regex("\\k")

local function is_kw(ch)
    return kw_re:match_str(ch) ~= nil
end

-- Native-equivalent <C-w> region: optional trailing blanks, then one run of
-- keyword or non-keyword-non-blank chars. Returned as (chars, bytes).
local function cw_region(before)
    local cs = vim.fn.split(before, "\\zs")
    local i = #cs
    local n, b = 0, 0
    while i > 0 and cs[i]:match("^%s+$") do
        n, b, i = n + 1, b + #cs[i], i - 1
    end
    if i > 0 then
        local class = is_kw(cs[i])
        while i > 0 and not cs[i]:match("^%s+$") and is_kw(cs[i]) == class do
            n, b, i = n + 1, b + #cs[i], i - 1
        end
    end
    return n, b
end

-- <C-u> region: back to the first non-blank, or to column 0 from inside the
-- indent.
local function cu_region(before)
    local indent = before:match("^%s*")
    local keep = #indent < #before and #indent or 0
    return chars(before:sub(keep + 1)), #before - keep
end

local function count_plain(s, sub)
    local n, i = 0, 1
    while true do
        local f = s:find(sub, i, true)
        if not f then
            break
        end
        n, i = n + 1, f + #sub
    end
    return n
end

local function pair_by_close(ctx, close)
    for _, pair in ipairs(config.index.by_close_first[close:sub(1, 1)] or {}) do
        if pair.close == close and gates.pair_active(ctx, pair) then
            return pair
        end
    end
    return nil
end

-- Shared by <C-w>/<C-u>: wipe the computed region and every marked closer
-- stacked at the cursor whose opener falls inside it — no orphans.
local function wipe(ctx, region_chars, region_bytes, native)
    if region_chars == 0 then
        return native
    end
    local row0 = ctx.row - 1
    local region = ctx.before:sub(#ctx.before - region_bytes + 1)
    local budget = {}
    local col = ctx.col
    local del_chars = 0
    local handles = {}
    while true do
        local close, handle = marks.closer_at(ctx.buf, row0, col)
        if not close then
            break
        end
        local pair = pair_by_close(ctx, close)
        if not pair then
            break
        end
        if budget[pair] == nil then
            if pair.open == pair.close then
                -- Symmetric pairs can't be counted open-minus-close; an odd
                -- occurrence count means one unmatched opener in the region.
                budget[pair] = count_plain(region, pair.open) % 2
            else
                budget[pair] = count_plain(region, pair.open) - count_plain(region, pair.close)
            end
        end
        if budget[pair] <= 0 then
            break
        end
        budget[pair] = budget[pair] - 1
        del_chars = del_chars + chars(close)
        table.insert(handles, handle)
        col = col + #close
    end
    for _, handle in ipairs(handles) do
        marks.consume(ctx.buf, handle)
    end
    return K.bs:rep(region_chars) .. K.del:rep(del_chars)
end

function M.cw()
    if disabled() or not config.options.deletion then
        return K.cw
    end
    local ctx = gates.make_ctx()
    local n, b = cw_region(ctx.before)
    return wipe(ctx, n, b, K.cw)
end

function M.cu()
    if disabled() or not config.options.deletion then
        return K.cu
    end
    local ctx = gates.make_ctx()
    local n, b = cu_region(ctx.before)
    return wipe(ctx, n, b, K.cu)
end

-- The <C-o> hop briefly leaves insert mode; without eventignore that fires
-- InsertLeave/ModeChanged storms (diagnostics, LSP) on every block open —
-- mini.pairs' hard-learned guard, restore scheduled with a cache so nested
-- invocations in one batch can't clobber the saved values.
local saved = {}
local GUARD = {
    eventignore = "InsertLeavePre,InsertLeave,InsertEnter,TextChanged,ModeChanged",
    lazyredraw = true,
}

local function guard_options(buf)
    for opt, val in pairs(GUARD) do
        if saved[opt] == nil then
            saved[opt] = vim.o[opt]
        end
        vim.o[opt] = val
    end
    vim.schedule(function()
        for opt in pairs(GUARD) do
            if saved[opt] ~= nil then
                vim.o[opt] = saved[opt]
                saved[opt] = nil
            end
        end
        -- The guard also suppressed the plugin's own InsertLeave*-driven
        -- expectation upkeep; settle it here instead.
        if vim.api.nvim_buf_is_valid(buf) then
            marks.check(buf)
        end
    end)
end

function M.cr()
    if disabled() or not config.options.expand_cr then
        return K.cr
    end
    local ctx = gates.make_ctx()
    local pair = surrounding_pair(ctx, true)
    if not pair then
        return K.cr
    end
    local row0 = ctx.row - 1
    local was_marked = marks.closer_at(ctx.buf, row0, ctx.col) ~= nil
    guard_options(ctx.buf)
    marks.expect_expand(ctx.buf, row0, pair.open, pair.close, was_marked)
    return K.cr_expand
end

function M._unexpand()
    local buf = vim.api.nvim_get_current_buf()
    local row0 = vim.api.nvim_win_get_cursor(0)[1] - 1
    if not marks.unexpand(buf, row0) then
        vim.api.nvim_feedkeys(K.bs, "n", false)
    end
end

return M
