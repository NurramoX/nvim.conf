local config = require("pairs.config")
local gates = require("pairs.gates")
local marks = require("pairs.marks")

local M = {}

local wrap_ns = vim.api.nvim_create_namespace("pairs.fastwrap")

local HINTS = "qwertasdfgzxcvbyuiophjklnm"

-- \k-based word runs: iskeyword- and multibyte-aware where Lua's %w is
-- byte-bound ASCII.
local WORD_HEAD = [[^\%(\k\@!\S\)*\k\+]]
local WORD_TAIL = [[\%(\k\@!\S\)*\k\+$]]

local function word_run_head(s)
    local m = vim.fn.matchstr(s, WORD_HEAD)
    return m ~= "" and m or nil
end

local function disabled()
    if vim.g.pairs_disable or vim.b.pairs_disable then
        return true
    end
    return vim.bo.buftype == "prompt" or vim.bo.filetype == "TelescopePrompt"
end

local function active_pairs(ctx)
    local out = {}
    for _, pair in ipairs(config.index.pairs) do
        if gates.pair_active(ctx, pair) then
            table.insert(out, pair)
        end
    end
    return out
end

-- Nearest textual occurrence of any active close at/after byte col;
-- ties prefer the longest close. Returns 0-based col and the close string.
local function find_closer(ctx, line, from_col)
    local best_col, best_close
    for _, pair in ipairs(active_pairs(ctx)) do
        local f = line:find(pair.close, from_col + 1, true)
        if f then
            local col = f - 1
            if not best_col or col < best_col
                or (col == best_col and #pair.close > #best_close) then
                best_col, best_close = col, pair.close
            end
        end
    end
    return best_col, best_close
end

-- Top-level bracket/quote groups in s, matched over the active pair set.
-- Returns the last group's (start, end) byte range (1-based, inclusive)
-- when it closes exactly at the end of s.
local function trailing_group(ctx, s)
    local pairs_list = active_pairs(ctx)
    local stack = {}
    local last_start, last_end
    local i = 1
    while i <= #s do
        local matched
        for _, pair in ipairs(pairs_list) do
            if pair.open ~= pair.close and s:sub(i, i + #pair.close - 1) == pair.close
                and #stack > 0 and stack[#stack].pair == pair then
                local top = table.remove(stack)
                if #stack == 0 then
                    last_start, last_end = top.start, i + #pair.close - 1
                end
                matched = #pair.close
                break
            end
        end
        if not matched then
            for _, pair in ipairs(pairs_list) do
                if s:sub(i, i + #pair.open - 1) == pair.open then
                    if pair.open == pair.close then
                        local f = s:find(pair.close, i + #pair.open, true)
                        if f and #stack == 0 then
                            last_start, last_end = i, f + #pair.close - 1
                            matched = f + #pair.close - i
                        elseif f then
                            matched = f + #pair.close - i
                        end
                        break
                    end
                    table.insert(stack, { pair = pair, start = i })
                    matched = #pair.open
                    break
                end
            end
        end
        i = i + (matched or 1)
    end
    if last_end == #s then
        return last_start, last_end
    end
    return nil
end

-- One warp unit after byte position `pos` (0-based): blanks, then a bracket
-- group / quoted span / punct-prefixed word run / punct run. A leading
-- active closer is never a unit — warping past sibling closers corrupts
-- nesting. Returns the unit's byte length or nil.
local function unit_after(ctx, line, pos)
    local s = line:sub(pos + 1)
    local blanks = s:match("^%s*")
    local rest = s:sub(#blanks + 1)
    if rest == "" then
        return nil
    end
    for _, pair in ipairs(active_pairs(ctx)) do
        if pair.open ~= pair.close and rest:sub(1, #pair.close) == pair.close then
            return nil
        end
    end
    for _, pair in ipairs(active_pairs(ctx)) do
        if rest:sub(1, #pair.open) == pair.open then
            local e
            if pair.open == pair.close then
                local f = rest:find(pair.close, #pair.open + 1, true)
                e = f and (f + #pair.close - 1)
            else
                local depth, i = 1, #pair.open + 1
                while i <= #rest do
                    if rest:sub(i, i + #pair.open - 1) == pair.open then
                        depth, i = depth + 1, i + #pair.open
                    elseif rest:sub(i, i + #pair.close - 1) == pair.close then
                        depth = depth - 1
                        if depth == 0 then
                            e = i + #pair.close - 1
                            break
                        end
                        i = i + #pair.close
                    else
                        i = i + 1
                    end
                end
            end
            return e and (#blanks + e) or nil
        end
    end
    local tok = word_run_head(rest) or rest:match("^[^%s]+")
    if tok then
        return #blanks + #tok
    end
    return nil
end

function M.fastwarp()
    if disabled() then
        return
    end
    local ctx = gates.make_ctx()
    local row0 = ctx.row - 1
    local ccol, close = find_closer(ctx, ctx.line, ctx.col)
    if not ccol then
        return
    end
    local unit = unit_after(ctx, ctx.line, ccol + #close)
    if not unit then
        return
    end
    local was_marked, handle = marks.closer_at(ctx.buf, row0, ccol)
    if was_marked then
        marks.consume(ctx.buf, handle)
    end
    vim.api.nvim_buf_set_text(ctx.buf, row0, ccol, row0, ccol + #close, {})
    vim.api.nvim_buf_set_text(ctx.buf, row0, ccol + unit, row0, ccol + unit, { close })
    if was_marked then
        marks.place(ctx.buf, row0, ccol + unit, close)
    end
    vim.api.nvim_win_set_cursor(0, { ctx.row, ccol + unit })
end

-- One warp unit before the closer at byte col (0-based). Mirrors
-- unit_after: trailing group / punct-suffixed word / punct run, plus any
-- blanks between unit and closer.
local function unit_before(ctx, line, ccol, close)
    local s = line:sub(1, ccol)
    local blanks = s:match("%s*$")
    local core = s:sub(1, #s - #blanks)
    if core == "" then
        return nil
    end
    local gs, ge = trailing_group(ctx, core)
    if ge == #core then
        return #blanks + (ge - gs + 1)
    end
    local tok = vim.fn.matchstr(core, WORD_TAIL)
    if tok == "" then
        tok = core:match("[^%s]+$")
    end
    if not tok then
        return nil
    end
    -- Never drag the closer over brackets it doesn't own.
    for _, pair in ipairs(active_pairs(ctx)) do
        if tok:find(pair.open, 1, true) or (pair.close ~= close and tok:find(pair.close, 1, true)) then
            return nil
        end
    end
    return #blanks + #tok
end

function M.fastwarp_back()
    if disabled() then
        return
    end
    local ctx = gates.make_ctx()
    local row0 = ctx.row - 1
    local ccol, close = find_closer(ctx, ctx.line, ctx.col)
    if not ccol then
        return
    end
    local unit = unit_before(ctx, ctx.line, ccol, close)
    if not unit then
        return
    end
    local target = ccol - unit
    if target < ctx.col then
        return
    end
    local was_marked, handle = marks.closer_at(ctx.buf, row0, ccol)
    if was_marked then
        marks.consume(ctx.buf, handle)
    end
    vim.api.nvim_buf_set_text(ctx.buf, row0, ccol, row0, ccol + #close, {})
    vim.api.nvim_buf_set_text(ctx.buf, row0, target, row0, target, { close })
    if was_marked then
        marks.place(ctx.buf, row0, target, close)
    end
    vim.api.nvim_win_set_cursor(0, { ctx.row, target })
end

local JUMP_OUT_LINES = 50

function M.jump_out()
    if disabled() then
        return
    end
    local ctx = gates.make_ctx()
    local last = vim.api.nvim_buf_line_count(ctx.buf)
    for row = ctx.row, math.min(ctx.row + JUMP_OUT_LINES, last) do
        local line = row == ctx.row and ctx.line
            or vim.api.nvim_buf_get_lines(ctx.buf, row - 1, row, false)[1]
        local from = row == ctx.row and ctx.col or 0
        local ccol, close = find_closer(ctx, line, from)
        if ccol then
            pcall(vim.api.nvim_win_set_cursor, 0, { row, ccol + #close })
            return
        end
    end
end

-- Innermost unmatched opener before the cursor (non-quote pairs; quote
-- state on a line is ambiguous without parsing strings).
local function pending_opener(ctx)
    local stack = {}
    local i = 1
    while i <= #ctx.before do
        local matched
        for _, pair in ipairs(active_pairs(ctx)) do
            if pair.open ~= pair.close then
                if #stack > 0 and stack[#stack] == pair
                    and ctx.before:sub(i, i + #pair.close - 1) == pair.close then
                    table.remove(stack)
                    matched = #pair.close
                    break
                elseif ctx.before:sub(i, i + #pair.open - 1) == pair.open then
                    table.insert(stack, pair)
                    matched = #pair.open
                    break
                end
            end
        end
        i = i + (matched or 1)
    end
    return stack[#stack]
end

local function wrap_sites(ctx)
    local sites, seen = {}, {}
    local function add(col)
        if col > ctx.col and col <= #ctx.line and not seen[col] then
            seen[col] = true
            table.insert(sites, col)
        end
    end
    local i = ctx.col
    while true do
        local m = vim.fn.matchstrpos(ctx.line, [[\k\+]], i)
        if m[2] < 0 then
            break
        end
        add(m[3])
        i = m[3]
    end
    for _, pair in ipairs(active_pairs(ctx)) do
        local from = ctx.col + 1
        while true do
            local f = ctx.line:find(pair.close, from + 1, true)
            if not f then
                break
            end
            add(f - 1)
            from = f
        end
    end
    if #ctx.line > ctx.col then
        add(#ctx.line)
    end
    table.sort(sites)
    return sites
end

function M.fastwrap()
    if disabled() then
        return
    end
    local ctx = gates.make_ctx()
    local row0 = ctx.row - 1

    local pending_close, handle = marks.closer_at(ctx.buf, row0, ctx.col)
    local opener
    if not pending_close then
        opener = pending_opener(ctx)
        if not opener then
            return
        end
    end
    local close = pending_close or opener.close

    local sites = wrap_sites(ctx)
    if pending_close then
        -- Sites inside (or splitting) the pending closer's own text would
        -- corrupt the buffer when the closer is moved onto them.
        sites = vim.tbl_filter(function(col)
            return col >= ctx.col + #close
        end, sites)
    end
    if #sites == 0 then
        return
    end

    local by_hint = {}
    vim.api.nvim_buf_set_extmark(ctx.buf, wrap_ns, row0, ctx.col, {
        end_row = row0,
        end_col = #ctx.line,
        hl_group = "PairsFastwrapShadow",
    })
    for n, col in ipairs(sites) do
        local hint = HINTS:sub(n, n)
        if hint == "" then
            break
        end
        by_hint[hint] = col
        vim.api.nvim_buf_set_extmark(ctx.buf, wrap_ns, row0, math.min(col, #ctx.line - 1), {
            virt_text = { { hint, "PairsFastwrapHint" } },
            virt_text_pos = col >= #ctx.line and "eol" or "overlay",
        })
    end
    vim.cmd.redraw()
    local ok, ch = pcall(vim.fn.getcharstr)
    vim.api.nvim_buf_clear_namespace(ctx.buf, wrap_ns, 0, -1)
    if not ok or not by_hint[ch] then
        return
    end
    local site = by_hint[ch]

    if pending_close then
        marks.consume(ctx.buf, handle)
        vim.api.nvim_buf_set_text(ctx.buf, row0, ctx.col, row0, ctx.col + #close, {})
        local target = site - #close
        vim.api.nvim_buf_set_text(ctx.buf, row0, target, row0, target, { close })
        marks.place(ctx.buf, row0, target, close)
    else
        vim.api.nvim_buf_set_text(ctx.buf, row0, site, row0, site, { close })
        marks.place(ctx.buf, row0, site, close)
    end
end

return M
