local config = require("surround.config")
local spec = require("surround.spec")
local search = require("surround.search")

local M = {}

-- Dot-repeat cache. A fresh action (via the expr map / `operator`) resets it;
-- `.` re-invokes the operatorfunc directly, so the resolved specs replay.
M.cache = {}

local ns = vim.api.nvim_create_namespace("surround.flash")

local function is_disabled()
    return vim.g.surround_disable == true or vim.b.surround_disable == true
end

local function echo(msg)
    if config.options.silent then
        return
    end
    vim.api.nvim_echo({ { "(surround) " .. msg, "WarningMsg" } }, true, {})
end

-- Read a single-character identifier; nil on <Esc>/<C-c>/cancel.
local function read_id()
    local ok, ch = pcall(vim.fn.getcharstr)
    if not ok or ch == "" or ch == "\27" or ch == "\3" then
        return nil
    end
    return ch
end

-- Resolve a spec for `kind` ("input"|"output"), using/populating the cache.
local function get_spec(kind, use_cache)
    if not use_cache then
        M.cache = {}
    end
    if use_cache and M.cache[kind] ~= nil then
        return M.cache[kind]
    end
    local char = read_id()
    if char == nil then
        return nil
    end
    local res = spec.resolve(char, kind)
    if res == nil then
        return nil
    end
    if use_cache then
        M.cache[kind] = res
    end
    return res
end

-- Cursor / region helpers (all 1-based lines and byte columns). ----------------

local function get_line_cols(line)
    return vim.fn.getline(line):len()
end

local function set_cursor(line, col)
    pcall(vim.api.nvim_win_set_cursor, 0, { line, col - 1 })
end

local function region_is_empty(region)
    return region.to == nil
end

-- Replace `region` (from/to inclusive, 1-based) with `text`. Empty region
-- (no `to`) inserts. `{}` deletes.
local function region_replace(region, text)
    local start_row, start_col = region.from.line - 1, region.from.col - 1
    local end_row, end_col
    if region_is_empty(region) then
        end_row, end_col = start_row, start_col
    else
        end_row, end_col = region.to.line - 1, region.to.col
        if end_row < vim.api.nvim_buf_line_count(0) and get_line_cols(end_row + 1) < end_col then
            end_row, end_col = end_row + 1, 0
        end
    end
    if type(text) == "string" then
        text = { text }
    end
    if #text > 0 then
        text = vim.split(table.concat(text, "\n"), "\n")
    end
    pcall(vim.api.nvim_buf_set_text, 0, start_row, start_col, end_row, end_col, text)
end

local function str_utfindex(s, i)
    return vim.str_utfindex(s, "utf-32", i)
end

local function str_byteindex(s, i)
    return vim.str_byteindex(s, "utf-32", i)
end

local function get_selection_type(mode)
    if mode == "char" or (mode == "visual" and vim.fn.visualmode() == "v") then
        return "charwise"
    end
    if mode == "line" or (mode == "visual" and vim.fn.visualmode() == "V") then
        return "linewise"
    end
    if mode == "block" or (mode == "visual" and vim.fn.visualmode() == "\22") then
        return "blockwise"
    end
end

-- Operator/visual marks as an inclusive {first, second} region pair.
local function get_marks_pos(mode)
    local mark1, mark2 = "[", "]"
    if mode == "visual" then
        mark1, mark2 = "<", ">"
    end
    local pos1 = vim.api.nvim_buf_get_mark(0, mark1)
    local pos2 = vim.api.nvim_buf_get_mark(0, mark2)
    local selection_type = get_selection_type(mode)

    -- Linewise: start past indent, end at last non-blank.
    if selection_type == "linewise" then
        local _, indent = vim.fn.getline(pos1[1]):find("^%s*")
        pos1[2] = indent
        pos2[2] = vim.fn.getline(pos2[1]):find("%s*$") - 2
    end

    pos1[2], pos2[2] = pos1[2] + 1, pos2[2] + 1

    -- Second mark: last byte of the last selected character (for col+1 insert).
    if mode == "visual" and vim.o.selection == "exclusive" then
        pos2[2] = pos2[2] - 1
    else
        local line2 = vim.fn.getline(pos2[1])
        local utf = str_utfindex(line2, math.min(#line2, pos2[2]))
        pos2[2] = str_byteindex(line2, utf)
    end

    return {
        first = { line = pos1[1], col = pos1[2] },
        second = { line = pos2[1], col = pos2[2] },
        selection_type = selection_type,
    }
end

-- Flash (extmark-tracked so it follows text through the right-to-left edits). --

local flash_timer, flash_buf

function M.clear_flash()
    if flash_timer and not flash_timer:is_closing() then
        flash_timer:stop()
        flash_timer:close()
    end
    flash_timer = nil
    if flash_buf and vim.api.nvim_buf_is_valid(flash_buf) then
        pcall(vim.api.nvim_buf_clear_namespace, flash_buf, ns, 0, -1)
    end
    flash_buf = nil
end

-- Only tear down when the buffer being wiped is the one holding the flash;
-- wiping an unrelated buffer must not cancel a pending flash elsewhere.
function M.on_bufwipeout(buf)
    if flash_buf == buf then
        M.clear_flash()
    end
end

-- Mark `text` (already inserted at 1-based line/col) for flashing.
local function put_flash(text, line, col)
    if not config.options.highlight.enable or text == "" then
        return
    end
    local row, scol = line - 1, col - 1
    local lines = vim.split(text, "\n", { plain = true })
    local end_row = row + (#lines - 1)
    local end_col = (#lines == 1) and (scol + #text) or #lines[#lines]
    pcall(vim.api.nvim_buf_set_extmark, 0, ns, row, scol, {
        end_row = end_row,
        end_col = end_col,
        hl_group = "SurroundFlash",
    })
end

local function commit_flash()
    if not config.options.highlight.enable then
        return
    end
    local buf = vim.api.nvim_get_current_buf()
    flash_buf = buf
    local timer = vim.uv.new_timer()
    flash_timer = timer
    timer:start(config.options.highlight.duration, 0, vim.schedule_wrap(function()
        if not timer:is_closing() then
            timer:close()
        end
        if flash_timer == timer then
            flash_timer = nil
        end
        if flash_buf == buf and vim.api.nvim_buf_is_valid(buf) then
            pcall(vim.api.nvim_buf_clear_namespace, buf, ns, 0, -1)
            flash_buf = nil
        end
    end))
end

-- Options for a find, drawing count/method from the cache set by the expr map.
local function find_opts()
    local cur = vim.api.nvim_win_get_cursor(0)
    return {
        reference_region = { from = { line = cur[1], col = cur[2] + 1 } },
        n_lines = config.options.n_lines,
        n_times = M.cache.count or vim.v.count1,
        search_method = M.cache.search_method or config.options.search_method,
    }
end

-- Charwise wrap of `marks` with the resolved output `surr`.
local function do_add(marks, surr)
    M.clear_flash()
    local rcol = marks.second.col + 1
    region_replace({ from = { line = marks.second.line, col = rcol } }, surr.right)
    put_flash(surr.right, marks.second.line, rcol)
    region_replace({ from = marks.first }, surr.left)
    put_flash(surr.left, marks.first.line, marks.first.col)
    set_cursor(marks.first.line, marks.first.col + #surr.left)
    commit_flash()
end

-- Repeat the surrounding parts [count] times (2ysiw) -> ((word))). `did_count`
-- guards the cached spec: on dot-repeat the same output table is reused, so
-- without the flag `.` would :rep() it again and again.
local function apply_count(surr)
    if surr.did_count then
        return
    end
    local count = M.cache.count or vim.v.count1
    surr.left, surr.right = surr.left:rep(count), surr.right:rep(count)
    surr.did_count = true
end

-- Operatorfunc bodies (referenced by name from `operator`). --------------------

-- Add around a motion/textobject (mode from g@) or the visual selection.
function M.add(mode)
    if is_disabled() then
        return
    end
    local marks = get_marks_pos(mode)
    local surr = get_spec("output", mode ~= "visual")
    if surr == nil then
        return
    end
    apply_count(surr)
    do_add(marks, surr)
end

-- Add around the current line (first non-blank .. end of line).
function M.add_line()
    if is_disabled() then
        return
    end
    local line = vim.api.nvim_win_get_cursor(0)[1]
    local text = vim.fn.getline(line)
    local first_nonblank = text:find("%S")
    if first_nonblank == nil then
        return
    end
    local surr = get_spec("output", true)
    if surr == nil then
        return
    end
    apply_count(surr)
    do_add({
        first = { line = line, col = first_nonblank },
        second = { line = line, col = #text },
        selection_type = "charwise",
    }, surr)
end

function M.delete()
    local input = get_spec("input", true)
    if input == nil then
        return
    end
    local surr = search.find(input, find_opts())
    if surr == nil then
        echo("no surrounding found within " .. config.options.n_lines .. " lines")
        return
    end
    M.clear_flash()
    region_replace(surr.right, {})
    region_replace(surr.left, {})
    set_cursor(surr.left.from.line, surr.left.from.col)
end

function M.replace()
    local input = get_spec("input", true)
    if input == nil then
        return
    end
    local surr = search.find(input, find_opts())
    if surr == nil then
        echo("no surrounding found within " .. config.options.n_lines .. " lines")
        return
    end
    local new = get_spec("output", true)
    if new == nil then
        return
    end
    M.clear_flash()
    region_replace(surr.right, new.right)
    put_flash(new.right, surr.right.from.line, surr.right.from.col)
    region_replace(surr.left, new.left)
    put_flash(new.left, surr.left.from.line, surr.left.from.col)
    set_cursor(surr.left.from.line, surr.left.from.col + #new.left)
    commit_flash()
end

-- Build the expr-map RHS: set operatorfunc + reset cache, return keys that
-- trigger the operator. `ask_for_textobject` true = wait for a motion (add);
-- false = fire immediately via a trailing-space dummy motion (delete/change).
function M.operator(task, ask_for_textobject)
    if is_disabled() then
        return "<Esc>"
    end
    M.cache = { count = vim.v.count1 }
    vim.o.operatorfunc = "v:lua.require'surround.actions'." .. task
    return "<Cmd>redraw<CR>g@" .. (ask_for_textobject and "" or " ")
end

return M
