local config = require("pairs.config")

local M = {}

M.ns = vim.api.nvim_create_namespace("pairs")
-- Un-expand records get their own namespace: closer_at prunes unknown ids
-- in M.ns, and the contract wants one namespace per concern.
M.ns_rec = vim.api.nvim_create_namespace("pairs.records")

-- Closer-length side tables and pending expectations, per buffer.
-- closers[buf][mark_id] = close string; pending[buf] = expectation list;
-- records[buf] = <CR>-expansion records for un-expand.
local closers = {}
local pending = {}
local records = {}

local MAX_RECORDS = 20
local MAX_EVENTS = 6

local function line_at(buf, row0)
    return vim.api.nvim_buf_get_lines(buf, row0, row0 + 1, false)[1]
end

-- A closer mark is a range over the closer text. right_gravity keeps it
-- glued to the closer while text is typed at its start col; end gravity off
-- keeps chars typed after the closer outside; invalidate kills it when the
-- closer text is deleted (a stale point mark on surviving text would make
-- typeover skip the wrong char).
function M.place(buf, row0, col, close)
    local ok, id = pcall(vim.api.nvim_buf_set_extmark, buf, M.ns, row0, col, {
        end_row = row0,
        end_col = col + #close,
        right_gravity = true,
        end_right_gravity = false,
        invalidate = true,
    })
    if not ok then
        return nil
    end
    closers[buf] = closers[buf] or {}
    closers[buf][id] = close
    return id
end

local function text_at(buf, row0, col, expected)
    local line = line_at(buf, row0)
    return line ~= nil and line:sub(col + 1, col + #expected) == expected
end

-- A close expectation is satisfied only when the closer text sits at the
-- predicted position AND the rest of the line equals the snapshot taken at
-- emission time. Text alone is not enough: mid-emission (opener inserted,
-- closer not yet) a pre-existing identical char at the predicted position
-- would false-match; the tail comparison cannot pass until the closer has
-- actually been inserted, because insertion shifts the old tail right.
local function close_expectation_met(buf, e)
    if not text_at(buf, e.row0, e.col, e.close) then
        return false
    end
    local line = line_at(buf, e.row0)
    return line ~= nil and line:sub(e.col + #e.close + 1) == e.rest
end

-- The single source of truth for "is there an auto-inserted closer starting
-- exactly at (row0, col)". Pending expectations count: right after a pair is
-- typed, the mark may not be placed yet, but the closer is just as much ours.
function M.closer_at(buf, row0, col)
    for i, e in ipairs(pending[buf] or {}) do
        if e.kind == "close" and e.row0 == row0 and e.col == col
            and close_expectation_met(buf, e) then
            -- Promote: the state is verified right now, but keys still in
            -- the typeahead (e.g. the <CR> of `{<CR>` typed as one batch)
            -- may move the closer before any autocmd hook fires — solidify
            -- while the prediction holds. place() is pcall-guarded, so a
            -- textlocked caller just keeps the pending handle.
            local id = M.place(buf, e.row0, e.col, e.close)
            if id then
                table.remove(pending[buf], i)
                return e.close, { id = id }
            end
            return e.close, { pending = e }
        end
    end
    local marks = vim.api.nvim_buf_get_extmarks(buf, M.ns,
        { row0, col }, { row0, col }, { details = true })
    for _, m in ipairs(marks) do
        local id, mrow, mcol, details = m[1], m[2], m[3], m[4]
        local close = closers[buf] and closers[buf][id]
        if details.invalid or not close then
            vim.api.nvim_buf_del_extmark(buf, M.ns, id)
            if closers[buf] then
                closers[buf][id] = nil
            end
        elseif mrow == row0 and mcol == col and text_at(buf, row0, col, close) then
            return close, { id = id }
        end
    end
    return nil
end

function M.consume(buf, handle)
    if not handle then
        return
    end
    if handle.pending then
        local list = pending[buf] or {}
        for i, e in ipairs(list) do
            if e == handle.pending then
                table.remove(list, i)
                break
            end
        end
    elseif handle.id then
        vim.api.nvim_buf_del_extmark(buf, M.ns, handle.id)
        if closers[buf] then
            closers[buf][handle.id] = nil
        end
    end
end

function M.expect_close(buf, row0, col, close, rest)
    pending[buf] = pending[buf] or {}
    table.insert(pending[buf], {
        kind = "close", row0 = row0, col = col, close = close,
        rest = rest or "", events = 0,
    })
    vim.schedule(function()
        if vim.api.nvim_buf_is_valid(buf) then
            M.check(buf)
        end
    end)
end

function M.expect_expand(buf, row0, open, close, was_marked)
    pending[buf] = pending[buf] or {}
    table.insert(pending[buf], {
        kind = "expand", row0 = row0, open = open, close = close,
        was_marked = was_marked, events = 0,
    })
    vim.schedule(function()
        if vim.api.nvim_buf_is_valid(buf) then
            M.check(buf)
        end
    end)
end

local function add_record(buf, rec)
    records[buf] = records[buf] or {}
    table.insert(records[buf], rec)
    if #records[buf] > MAX_RECORDS then
        local old = table.remove(records[buf], 1)
        vim.api.nvim_buf_del_extmark(buf, M.ns_rec, old.open_id)
        vim.api.nvim_buf_del_extmark(buf, M.ns_rec, old.close_id)
    end
end

local function try_consume_expand(buf, e)
    local open_line = line_at(buf, e.row0)
    local mid_line = line_at(buf, e.row0 + 1)
    local close_line = line_at(buf, e.row0 + 2)
    if not open_line or not mid_line or not close_line then
        return false
    end
    if open_line:sub(-#e.open) ~= e.open or mid_line:match("^%s*$") == nil then
        return false
    end
    local indent = close_line:match("^%s*")
    if close_line:sub(#indent + 1, #indent + #e.close) ~= e.close then
        return false
    end
    local open_col = #open_line - #e.open
    local open_id = vim.api.nvim_buf_set_extmark(buf, M.ns_rec, e.row0, open_col, {
        end_row = e.row0,
        end_col = #open_line,
        right_gravity = false,
        end_right_gravity = false,
        invalidate = true,
    })
    local close_id = vim.api.nvim_buf_set_extmark(buf, M.ns_rec, e.row0 + 2, #indent, {
        end_row = e.row0 + 2,
        end_col = #indent + #e.close,
        right_gravity = false,
        end_right_gravity = false,
        invalidate = true,
    })
    add_record(buf, {
        open_id = open_id, close_id = close_id,
        open = e.open, close = e.close, was_marked = e.was_marked,
    })
    return true
end

-- Consumption runs from InsertCharPre (fires even mid-macro, before the next
-- key lands), TextChangedI, InsertLeavePre, and a scheduled tick. Content is
-- re-verified on every attempt, so multiple hooks are safe and batch-replayed
-- macros consume at the first hook whose buffer state matches.
function M.check(buf)
    local list = pending[buf]
    if not list or #list == 0 then
        return
    end
    local i = 1
    while i <= #list do
        local e = list[i]
        local done = false
        if e.kind == "close" then
            if close_expectation_met(buf, e) then
                done = pcall(M.place, buf, e.row0, e.col, e.close) ~= false
            end
        else
            local ok, consumed = pcall(try_consume_expand, buf, e)
            done = ok and consumed
        end
        e.events = e.events + 1
        if done or e.events > MAX_EVENTS then
            table.remove(list, i)
        else
            i = i + 1
        end
    end
end

function M.drop_pending(buf)
    -- Final chance before discarding: InsertLeave arrives after the last
    -- text change of the session.
    M.check(buf)
    pending[buf] = nil
    -- Sweep invalidated closer marks; closer_at only prunes the exact
    -- position it is asked about, so bulk deletions would otherwise leak
    -- side-table entries.
    local known = closers[buf]
    if known then
        for id in pairs(known) do
            local pos = vim.api.nvim_buf_get_extmark_by_id(buf, M.ns, id, { details = true })
            if #pos == 0 or (pos[3] and pos[3].invalid) then
                vim.api.nvim_buf_del_extmark(buf, M.ns, id)
                known[id] = nil
            end
        end
    end
end

-- Un-expand support -------------------------------------------------------

local function record_state(buf, rec)
    local open_pos = vim.api.nvim_buf_get_extmark_by_id(buf, M.ns_rec, rec.open_id, { details = true })
    local close_pos = vim.api.nvim_buf_get_extmark_by_id(buf, M.ns_rec, rec.close_id, { details = true })
    if #open_pos == 0 or #close_pos == 0
        or (open_pos[3] and open_pos[3].invalid)
        or (close_pos[3] and close_pos[3].invalid) then
        return nil
    end
    local orow, ocol = open_pos[1], open_pos[2]
    local crow, ccol = close_pos[1], close_pos[2]
    if crow ~= orow + 2 then
        return nil
    end
    local mid = line_at(buf, orow + 1)
    if not mid or mid:match("^%s*$") == nil then
        return nil
    end
    if not text_at(buf, orow, ocol, rec.open) or not text_at(buf, crow, ccol, rec.close) then
        return nil
    end
    -- Anything but indent before the closer means the user edited the close
    -- line; collapsing would splice their text away.
    local close_line = line_at(buf, crow)
    if close_line:sub(1, ccol):match("^%s*$") == nil then
        return nil
    end
    return { orow = orow, ocol = ocol, crow = crow, ccol = ccol }
end

local function drop_record(buf, rec)
    local list = records[buf] or {}
    for i, r in ipairs(list) do
        if r == rec then
            table.remove(list, i)
            break
        end
    end
    vim.api.nvim_buf_del_extmark(buf, M.ns_rec, rec.open_id)
    vim.api.nvim_buf_del_extmark(buf, M.ns_rec, rec.close_id)
end

-- True when the cursor sits on the still-empty middle line of a tracked
-- expansion; used by the <BS> expr handler to decide before committing keys.
function M.unexpand_candidate(buf, row0)
    for _, rec in ipairs(records[buf] or {}) do
        local st = record_state(buf, rec)
        if st and st.orow + 1 == row0 then
            return rec, st
        end
    end
    return nil
end

function M.unexpand(buf, row0)
    local rec, st = M.unexpand_candidate(buf, row0)
    if not rec then
        return false
    end
    local open_line = line_at(buf, st.orow)
    local close_line = line_at(buf, st.crow)
    -- set_lines relocates rather than invalidates the closer's own mark;
    -- retire it explicitly so the re-place below cannot double-mark.
    local _, handle = M.closer_at(buf, st.crow, st.ccol)
    M.consume(buf, handle)
    local new_line = open_line .. close_line:sub(st.ccol + 1)
    vim.api.nvim_buf_set_lines(buf, st.orow, st.crow + 1, false, { new_line })
    vim.api.nvim_win_set_cursor(0, { st.orow + 1, #open_line })
    drop_record(buf, rec)
    if rec.was_marked then
        M.place(buf, st.orow, #open_line, rec.close)
    end
    return true
end

-- blink.cmp adoption ------------------------------------------------------

local function adopt_now(buf)
    if not vim.api.nvim_buf_is_valid(buf)
        or vim.api.nvim_get_current_buf() ~= buf
        or not vim.api.nvim_get_mode().mode:match("^i") then
        return
    end
    local pos = vim.api.nvim_win_get_cursor(0)
    local row0, col = pos[1] - 1, pos[2]
    local line = line_at(buf, row0) or ""
    if M.closer_at(buf, row0, col) then
        return
    end
    for _, p in ipairs(config.index.pairs) do
        if not p.quote and #p.open == 1 and #p.close == 1
            and line:sub(col, col) == p.open
            and line:sub(col + 1, col + 1) == p.close then
            M.place(buf, row0, col, p.close)
            return
        end
    end
end

-- blink's accept autocmd is scheduled and its semantic-token auto-brackets
-- phase lands asynchronously after it; check now, next tick, and once more
-- shortly after.
function M.adopt(buf)
    adopt_now(buf)
    vim.schedule(function()
        adopt_now(buf)
    end)
    vim.defer_fn(function()
        adopt_now(buf)
    end, 120)
end

function M.wipe(buf)
    closers[buf] = nil
    pending[buf] = nil
    records[buf] = nil
end

-- Test introspection.
function M._state()
    return { closers = closers, pending = pending, records = records }
end

return M
