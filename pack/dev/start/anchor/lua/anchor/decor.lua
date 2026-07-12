-- Readability decorations for yaml/helm buffers: document seams, footgun
-- highlights, top-level key emphasis, and the helm template-span group.
-- One extmark namespace per concern; repaint = clear + requery, debounced
-- off the typing path; a bigfile valve turns the whole engine off.

local M = {}

local ns = {
    seams = vim.api.nvim_create_namespace("anchor.seams"),
    footguns = vim.api.nvim_create_namespace("anchor.footguns"),
    topkeys = vim.api.nvim_create_namespace("anchor.topkeys"),
    template = vim.api.nvim_create_namespace("anchor.template"),
    hints = vim.api.nvim_create_namespace("anchor.hints"),
}
M._ns = ns

-- per-buffer state: { group = augroup id, timer = uv_timer?, retry = uv_timer? }
local buffers = {}
M._buffers = buffers

local FTS = { helm = true, yaml = true, ["yaml.helm-values"] = true }

local DEBOUNCE_MS = 80
local PARSER_RETRY_MS = 2500
local RULE = string.rep("─", 300)

-- Strings in YAML 1.2, booleans in YAML 1.1 (what k8s tooling speaks) —
-- the Norway problem. true/false parse as boolean_scalar and never reach
-- this check; single-letter y/n are deliberately excluded (go-yaml v2
-- dropped them, and they over-fire).
local NORWAY = { yes = true, no = true, on = true, off = true }

-- Pure: is this plain-scalar text a YAML 1.1 boolean footgun?
function M.is_norway(text)
    return NORWAY[text:lower()] == true
end

-- Pure: [start,end) byte span of tab-containing indentation, or nil.
-- YAML forbids tabs in indentation; flag from the first tab to the end of
-- the leading whitespace run.
function M.tab_indent_span(line)
    local ws = line:match("^[ \t]+")
    if not ws then
        return nil
    end
    local first = ws:find("\t", 1, true)
    if not first then
        return nil
    end
    return first - 1, #ws
end

-- Queries are compiled once and cached; a query that fails to compile
-- (grammar drift) disables its concern instead of erroring every repaint.
local SEAM_Q = '"---" @seam'
local VALUE_Q = [[
    (block_mapping_pair value: (flow_node (plain_scalar (string_scalar) @scalar)))
    (flow_pair value: (flow_node (plain_scalar (string_scalar) @scalar)))
]]
local TOPKEY_Q = "(document (block_node (block_mapping (block_mapping_pair key: (_) @key))))"
local DELIM_Q = '["{{" "{{-"] @open  ["}}" "-}}"] @close'

local query_cache = {}
local function get_query(lang, name, src)
    local key = lang .. "/" .. name
    if query_cache[key] == nil then
        local ok, q = pcall(vim.treesitter.query.parse, lang, src)
        query_cache[key] = ok and q or false
    end
    return query_cache[key] or nil
end

local function stop_close(timer)
    if timer then
        timer:stop()
        if not timer:is_closing() then
            timer:close()
        end
    end
end

local function over_valve(buf)
    local bigfile = require("anchor").config.bigfile
    local lines = vim.api.nvim_buf_line_count(buf)
    if lines > bigfile.lines then
        return true
    end
    return vim.api.nvim_buf_get_offset(buf, lines) > bigfile.bytes
end

-- The buffer's yaml content as a list of trees (the buffer's own tree for
-- yaml filetypes, the injected child trees for helm), plus the helm parser
-- when the buffer is a template. nil trees = no parser yet.
local function get_trees(buf)
    local ft = vim.bo[buf].filetype
    local lang = ft == "helm" and "helm" or "yaml"
    local ok, parser = pcall(vim.treesitter.get_parser, buf, lang)
    if not ok or not parser then
        return nil, nil
    end
    parser:parse(true)
    local yaml = {}
    if lang == "helm" then
        local child = parser:children().yaml
        if child then
            for _, tree in pairs(child:trees()) do
                yaml[#yaml + 1] = tree
            end
        end
        return yaml, parser
    end
    for _, tree in pairs(parser:trees()) do
        yaml[#yaml + 1] = tree
    end
    return yaml, nil
end

local function mark_seam(buf, row, line)
    line = line or ""
    vim.api.nvim_buf_set_extmark(buf, ns.seams, row, 0, {
        end_col = math.min(3, #line),
        hl_group = "AnchorDocLine",
    })
    -- Extend into a full-width rule only when the marker stands alone;
    -- an overlay must never cover real trailing content.
    if line:match("^%-%-%-%s*$") then
        vim.api.nvim_buf_set_extmark(buf, ns.seams, row, 0, {
            virt_text = { { RULE, "AnchorDocLine" } },
            virt_text_pos = "overlay",
        })
    end
end

local function paint_yaml_tree(buf, root, lines, decorations)
    if decorations.seams then
        local q = get_query("yaml", "seams", SEAM_Q)
        if q then
            for _, node in q:iter_captures(root, buf) do
                local row, col, _, ecol = node:range()
                if col == 0 and ecol == 3 then
                    mark_seam(buf, row, lines[row + 1])
                end
            end
        end
    end
    if decorations.footguns then
        local q = get_query("yaml", "values", VALUE_Q)
        if q then
            for _, node in q:iter_captures(root, buf) do
                if M.is_norway(vim.treesitter.get_node_text(node, buf)) then
                    local sr, sc, er, ec = node:range()
                    vim.api.nvim_buf_set_extmark(buf, ns.footguns, sr, sc, {
                        end_row = er,
                        end_col = ec,
                        hl_group = "AnchorFootgun",
                    })
                end
            end
        end
    end
    if decorations.top_keys then
        local q = get_query("yaml", "topkeys", TOPKEY_Q)
        if q then
            for _, node in q:iter_captures(root, buf) do
                local sr, sc, er, ec = node:range()
                vim.api.nvim_buf_set_extmark(buf, ns.topkeys, sr, sc, {
                    end_row = er,
                    end_col = ec,
                    hl_group = "AnchorTopKey",
                })
            end
        end
    end
end

-- Parser-less approximation: seams and root keys by line shape. Norway
-- needs quoting context, so it stays off without a parser.
local function paint_fallback(buf, lines, decorations)
    for i, line in ipairs(lines) do
        local row = i - 1
        if decorations.seams and line:match("^%-%-%-") then
            mark_seam(buf, row, line)
        end
        if decorations.top_keys then
            local key = line:match("^([^%s#%-][^:]*):")
            if key then
                vim.api.nvim_buf_set_extmark(buf, ns.topkeys, row, 0, {
                    end_col = #key,
                    hl_group = "AnchorTopKey",
                })
            end
        end
    end
end

-- The {{ … }} spans: pair delimiter tokens in document order. Bare
-- pipeline actions have no wrapper node and control actions span their
-- whole body, so token pairing is the only faithful source of spans.
local function paint_template_spans(buf, parser)
    local q = get_query("helm", "delims", DELIM_Q)
    if not q then
        return
    end
    for _, tree in pairs(parser:trees()) do
        local root = tree:root()
        local tokens = {}
        for id, node in q:iter_captures(root, buf) do
            local sr, sc, er, ec = node:range()
            tokens[#tokens + 1] = {
                open = q.captures[id] == "open",
                sr = sr,
                sc = sc,
                er = er,
                ec = ec,
            }
        end
        table.sort(tokens, function(a, b)
            if a.sr ~= b.sr then
                return a.sr < b.sr
            end
            return a.sc < b.sc
        end)
        local open = nil
        for _, t in ipairs(tokens) do
            if t.open then
                open = open or t
            elseif open then
                vim.api.nvim_buf_set_extmark(buf, ns.template, open.sr, open.sc, {
                    end_row = t.er,
                    end_col = t.ec,
                    hl_group = "@anchor.template",
                    priority = 105,
                })
                open = nil
            end
        end
    end
end

function M.repaint(buf)
    if not vim.api.nvim_buf_is_loaded(buf) then
        return
    end
    for _, n in pairs(ns) do
        vim.api.nvim_buf_clear_namespace(buf, n, 0, -1)
    end
    if not FTS[vim.bo[buf].filetype] then
        M.detach(buf)
        return
    end
    if over_valve(buf) then
        return
    end

    local decorations = require("anchor").config.decorations
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)

    if decorations.footguns then
        for i, line in ipairs(lines) do
            local s, e = M.tab_indent_span(line)
            if s then
                vim.api.nvim_buf_set_extmark(buf, ns.footguns, i - 1, s, {
                    end_col = e,
                    hl_group = "AnchorFootgun",
                })
            end
        end
    end

    local trees, helm_parser = get_trees(buf)
    if trees then
        for _, tree in ipairs(trees) do
            paint_yaml_tree(buf, tree:root(), lines, decorations)
        end
    else
        paint_fallback(buf, lines, decorations)
    end
    if helm_parser then
        paint_template_spans(buf, helm_parser)
        require("anchor.values").paint(buf, helm_parser)
    end
end

function M.schedule(buf)
    local state = buffers[buf]
    if not state then
        return
    end
    if not state.timer then
        state.timer = vim.uv.new_timer()
    end
    state.timer:stop()
    state.timer:start(DEBOUNCE_MS, 0, vim.schedule_wrap(function()
        if buffers[buf] and vim.api.nvim_buf_is_loaded(buf) then
            M.repaint(buf)
        end
    end))
end

local function has_parser(buf)
    local ft = vim.bo[buf].filetype
    local lang = ft == "helm" and "helm" or "yaml"
    return vim.treesitter.language.add(lang) == true
end

function M.attach(buf)
    if buffers[buf] then
        M.schedule(buf)
        return
    end
    local state = {
        group = vim.api.nvim_create_augroup("anchor" .. buf, { clear = true }),
    }
    buffers[buf] = state

    vim.api.nvim_create_autocmd(
        { "TextChanged", "TextChangedI", "InsertLeave", "BufWinEnter", "FileType" },
        {
            group = state.group,
            buffer = buf,
            callback = function()
                M.schedule(buf)
            end,
        }
    )
    vim.api.nvim_create_autocmd("BufWipeout", {
        group = state.group,
        buffer = buf,
        callback = function()
            M.detach(buf)
        end,
    })

    M.repaint(buf)
    -- The config auto-installs missing parsers asynchronously; one bounded
    -- retry picks up the freshly installed grammar without event glue.
    if not has_parser(buf) then
        state.retry = vim.uv.new_timer()
        state.retry:start(PARSER_RETRY_MS, 0, vim.schedule_wrap(function()
            local s = buffers[buf]
            if s then
                stop_close(s.retry)
                s.retry = nil
                if vim.api.nvim_buf_is_loaded(buf) then
                    M.repaint(buf)
                end
            end
        end))
    end
end

function M.detach(buf)
    local state = buffers[buf]
    if not state then
        return
    end
    buffers[buf] = nil
    stop_close(state.timer)
    stop_close(state.retry)
    pcall(vim.api.nvim_del_augroup_by_id, state.group)
    if vim.api.nvim_buf_is_loaded(buf) then
        for _, n in pairs(ns) do
            vim.api.nvim_buf_clear_namespace(buf, n, 0, -1)
        end
    end
end

return M
