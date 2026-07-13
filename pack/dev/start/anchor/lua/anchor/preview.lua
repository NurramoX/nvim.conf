-- Live `helm template` preview: one throwaway split that re-renders on
-- every write inside the chart while it stays open. Closing the split is
-- the whole teardown — the lifetime is disposable, not the freshness.

local M = {}

-- singleton: { win, buf, chart, args, group, timer, generation }
local state = nil

function M._get_state()
    return state
end

-- Symlink-proof path identity (macOS /var → /private/var, symlinked work
-- dirs): the chart root and every written path are compared in realpath
-- space, else live refresh silently dies on a prefix mismatch.
local function realpath(path)
    return vim.uv.fs_realpath(path) or vim.fs.normalize(path)
end

-- Pure: the helm argv for a chart file. Template manifests render alone
-- via --show-only; anything else in the chart renders the whole thing.
function M.build_args(chart, path)
    local args = { "helm", "template", "." }
    local rel = path:sub(#chart + 2)
    if rel:match("^templates/.+%.ya?ml$") then
        args[#args + 1] = "--show-only"
        args[#args + 1] = rel
    end
    return args
end

local function split_direction()
    local split = require("anchor").config.preview.split
    local map = { vsplit = "right", split = "below" }
    return map[split] or split
end

function M.render()
    if not state then
        return
    end
    -- The callback must verify the state INSTANCE, not just the counter: a
    -- retarget replaces the singleton and the fresh counter collides at 1,
    -- letting the old chart's late render land in the new chart's buffer.
    -- Identity catches cross-instance staleness; the counter orders renders
    -- within one instance.
    local s = state
    s.generation = s.generation + 1
    local gen = s.generation
    vim.system(s.args, { cwd = s.chart, text = true }, vim.schedule_wrap(function(out)
        if state ~= s or s.generation ~= gen or not vim.api.nvim_buf_is_valid(s.buf) then
            return
        end
        local lines
        if out.code == 0 then
            lines = vim.split(out.stdout or "", "\n")
        else
            lines = { ("# helm template failed (exit %d)"):format(out.code) }
            vim.list_extend(lines, vim.split(out.stderr or "", "\n"))
        end
        local cursor
        if vim.api.nvim_win_is_valid(s.win) then
            cursor = vim.api.nvim_win_get_cursor(s.win)
        end
        vim.bo[s.buf].modifiable = true
        vim.api.nvim_buf_set_lines(s.buf, 0, -1, false, lines)
        vim.bo[s.buf].modifiable = false
        if cursor and vim.api.nvim_win_is_valid(s.win) then
            local count = vim.api.nvim_buf_line_count(s.buf)
            pcall(vim.api.nvim_win_set_cursor, s.win, { math.min(cursor[1], count), cursor[2] })
        end
    end))
end

function M.schedule()
    if not state then
        return
    end
    if not state.timer then
        state.timer = vim.uv.new_timer()
    end
    state.timer:stop()
    state.timer:start(require("anchor").config.preview.debounce_ms, 0, vim.schedule_wrap(function()
        if state then
            M.render()
        end
    end))
end

function M.close()
    local s = state
    if not s then
        return
    end
    state = nil
    if s.timer then
        s.timer:stop()
        if not s.timer:is_closing() then
            s.timer:close()
        end
    end
    pcall(vim.api.nvim_del_augroup_by_id, s.group)
    if vim.api.nvim_win_is_valid(s.win) then
        pcall(vim.api.nvim_win_close, s.win, true)
    end
    if vim.api.nvim_buf_is_valid(s.buf) then
        pcall(vim.api.nvim_buf_delete, s.buf, { force = true })
    end
end

function M.open()
    if vim.fn.executable("helm") ~= 1 then
        vim.notify("anchor: helm executable not found (brew install helm)", vim.log.levels.WARN)
        return
    end
    local name = vim.api.nvim_buf_get_name(0)
    if name == "" then
        vim.notify("anchor: buffer has no file, no chart to render", vim.log.levels.WARN)
        return
    end
    local path = realpath(name)
    local chart = require("anchor.detect").chart_root(path)
    if not chart then
        vim.notify("anchor: no Chart.yaml above this file", vim.log.levels.WARN)
        return
    end

    M.close()

    local buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].buftype = "nofile"
    vim.bo[buf].bufhidden = "wipe"
    vim.bo[buf].swapfile = false
    pcall(vim.api.nvim_buf_set_name, buf, "anchor://preview")
    vim.bo[buf].filetype = "yaml"
    vim.keymap.set("n", "q", "<cmd>close<cr>", { buffer = buf, nowait = true, desc = "Close helm preview" })

    local win = vim.api.nvim_open_win(buf, false, { split = split_direction(), win = 0 })

    state = {
        win = win,
        buf = buf,
        chart = chart,
        args = M.build_args(chart, path),
        group = vim.api.nvim_create_augroup("anchorpreview", { clear = true }),
        generation = 0,
    }

    vim.api.nvim_create_autocmd("BufWritePost", {
        group = state.group,
        pattern = "*",
        callback = function(args)
            local written = realpath(args.match)
            if state and written:sub(1, #state.chart + 1) == state.chart .. "/" then
                M.schedule()
            end
        end,
    })
    vim.api.nvim_create_autocmd("WinClosed", {
        group = state.group,
        pattern = tostring(win),
        callback = function()
            M.close()
        end,
    })
    vim.api.nvim_create_autocmd("BufWipeout", {
        group = state.group,
        buffer = buf,
        callback = function()
            M.close()
        end,
    })

    M.render()
end

-- Same chart (or invoked from the preview window itself) → close;
-- a different chart → retarget the single preview instead.
function M.toggle()
    if state then
        local in_preview = vim.api.nvim_get_current_win() == state.win
        local name = vim.api.nvim_buf_get_name(0)
        local chart = nil
        if not in_preview and name ~= "" then
            chart = require("anchor.detect").chart_root(realpath(name))
        end
        if chart == nil or chart == state.chart then
            M.close()
            return
        end
    end
    M.open()
end

return M
