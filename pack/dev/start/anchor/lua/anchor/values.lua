-- Inline values hints: resolve every static .Values reference in a helm
-- template against the chart's values.yaml and show the result as inline
-- virtual text. Treesitter-only — no LSP round-trips. The yaml→table
-- parse and path resolution are pure and tested against fixtures.

local M = {}

-- chart_root -> { sec, nsec, tbl } keyed by values-file mtime
M._cache = {}

local function scalar_value(node, src)
    local t = node:type()
    local text = vim.treesitter.get_node_text(node, src)
    if t == "integer_scalar" or t == "float_scalar" then
        return tonumber(text) or text
    end
    if t == "boolean_scalar" then
        return text:lower() == "true"
    end
    if t == "null_scalar" then
        return vim.NIL
    end
    return text
end

local function node_to_value(node, src)
    local t = node:type()
    if t == "block_node" or t == "flow_node" then
        for child in node:iter_children() do
            if child:named() and child:type() ~= "anchor" and child:type() ~= "comment" then
                return node_to_value(child, src)
            end
        end
        return vim.NIL
    end
    if t == "plain_scalar" then
        local child = node:named_child(0)
        if child then
            return scalar_value(child, src)
        end
        return vim.treesitter.get_node_text(node, src)
    end
    if t == "double_quote_scalar" or t == "single_quote_scalar" then
        return vim.treesitter.get_node_text(node, src):sub(2, -2)
    end
    if t == "block_scalar" then
        local text = vim.treesitter.get_node_text(node, src)
        local body = text:match("^[^\n]*\n(.*)$") or ""
        local indent = body:match("^([ \t]*)")
        if indent and indent ~= "" then
            body = body:sub(#indent + 1):gsub("\n" .. indent, "\n")
        end
        return (body:gsub("%s+$", ""))
    end
    if t == "block_mapping" or t == "flow_mapping" then
        local out = {}
        for child in node:iter_children() do
            local ct = child:type()
            if ct == "block_mapping_pair" or ct == "flow_pair" then
                local k = child:field("key")[1]
                local v = child:field("value")[1]
                if k then
                    local key = node_to_value(k, src)
                    if key ~= vim.NIL and type(key) ~= "table" then
                        out[tostring(key)] = v and node_to_value(v, src) or vim.NIL
                    end
                end
            end
        end
        return out
    end
    if t == "block_sequence" or t == "flow_sequence" then
        local out = {}
        for child in node:iter_children() do
            local ct = child:type()
            if ct == "block_sequence_item" then
                local inner = child:named_child(0)
                out[#out + 1] = inner and node_to_value(inner, src) or vim.NIL
            elseif ct == "flow_node" then
                out[#out + 1] = node_to_value(child, src)
            end
        end
        return out
    end
    return vim.treesitter.get_node_text(node, src)
end

-- Pure: yaml source → table for the first document's root mapping.
-- Returns nil only when no yaml parser is available.
function M.parse(src)
    local ok, parser = pcall(vim.treesitter.get_string_parser, src, "yaml")
    if not ok or not parser then
        return nil
    end
    local tree = parser:parse()[1]
    if not tree then
        return nil
    end
    for doc in tree:root():iter_children() do
        if doc:type() == "document" then
            for child in doc:iter_children() do
                local t = child:type()
                if t == "block_node" or t == "flow_node" then
                    local v = node_to_value(child, src)
                    if type(v) == "table" then
                        return v
                    end
                    return {}
                end
            end
            return {}
        end
    end
    return {}
end

-- Pure: walk a dotted path. vim.NIL leaves count as found (the key exists
-- with a null value); a missing key or a scalar mid-path does not.
function M.resolve(tbl, path)
    local cur = tbl
    for _, seg in ipairs(path) do
        if type(cur) ~= "table" then
            return false
        end
        local nxt = cur[seg]
        if nxt == nil then
            return false
        end
        cur = nxt
    end
    return true, cur
end

-- Pure: display form of a resolved value.
function M.render(value, max_width)
    if value == vim.NIL then
        return "null"
    end
    local t = type(value)
    local text
    if t == "table" then
        if next(value) == nil then
            text = "{}"
        elseif vim.islist(value) then
            text = ("[%d]"):format(#value)
        else
            text = "{…}"
        end
    else
        text = tostring(value)
        if t == "string" then
            text = text:gsub("\n", "␤")
        end
    end
    if vim.fn.strchars(text) > max_width then
        text = vim.fn.strcharpart(text, 0, max_width - 1) .. "…"
    end
    return text
end

-- Values table for a chart, cached on the values file's mtime. nil when
-- the chart has no values file (no data means no hints, not all-∅).
function M.chart_values(chart_root)
    local cfg = require("anchor").config.hints
    local path = chart_root .. "/" .. cfg.values_file
    local st = vim.uv.fs_stat(path)
    if not st then
        M._cache[chart_root] = nil
        return nil
    end
    local hit = M._cache[chart_root]
    if hit and hit.sec == st.mtime.sec and hit.nsec == st.mtime.nsec then
        return hit.tbl
    end
    local f = io.open(path, "r")
    if not f then
        return nil
    end
    local src = f:read("*a")
    f:close()
    local tbl = M.parse(src)
    if not tbl then
        return nil
    end
    M._cache[chart_root] = { sec = st.mtime.sec, nsec = st.mtime.nsec, tbl = tbl }
    return tbl
end

function M.invalidate(chart_root)
    M._cache[chart_root] = nil
end

-- Both spellings of a values root: `.Values` (a field) and `$.Values`
-- (a selector on the root variable).
local REF_Q = [[
    (field name: (identifier) @dotroot (#eq? @dotroot "Values"))
    (selector_expression
        operand: (variable) @var
        field: (field_identifier) @varroot
        (#eq? @varroot "Values"))
]]
local DELIM_Q = '["{{" "{{-"] @open  ["}}" "-}}"] @close'

local query_cache = {}
local function get_query(name, src)
    if query_cache[name] == nil then
        local ok, q = pcall(vim.treesitter.query.parse, "helm", src)
        query_cache[name] = ok and q or false
    end
    return query_cache[name] or nil
end

-- Climb the selector chain leftward-nested above `node`, collecting the
-- field names: (.Values).image.tag → { "image", "tag" }.
local function climb(node, buf)
    local path = {}
    while true do
        local parent = node:parent()
        if not parent or parent:type() ~= "selector_expression" then
            break
        end
        local operand = parent:field("operand")[1]
        if not operand or not operand:equal(node) then
            break
        end
        local fi = parent:field("field")[1]
        if fi then
            path[#path + 1] = vim.treesitter.get_node_text(fi, buf)
        end
        node = parent
    end
    return path, node
end

-- All static .Values references in the buffer: { path, row, col } with
-- row/col at the end of the enclosing action's closing delimiter, where
-- the hint chunk belongs. Computed access via `index` is skipped.
function M.collect_refs(buf, parser)
    local ref_q = get_query("refs", REF_Q)
    local delim_q = get_query("delims", DELIM_Q)
    if not ref_q or not delim_q then
        return {}
    end

    local refs = {}
    for _, tree in pairs(parser:trees()) do
        local root = tree:root()

        local tokens = {}
        for id, node in delim_q:iter_captures(root, buf) do
            local sr, sc, er, ec = node:range()
            tokens[#tokens + 1] = { open = delim_q.captures[id] == "open", sr = sr, sc = sc, er = er, ec = ec }
        end
        table.sort(tokens, function(a, b)
            if a.sr ~= b.sr then
                return a.sr < b.sr
            end
            return a.sc < b.sc
        end)
        local spans = {}
        local open = nil
        for _, t in ipairs(tokens) do
            if t.open then
                open = open or t
            elseif open then
                spans[#spans + 1] = { sr = open.sr, sc = open.sc, er = t.er, ec = t.ec }
                open = nil
            end
        end
        local function enclosing_close(r, c)
            for _, s in ipairs(spans) do
                if (s.sr < r or (s.sr == r and s.sc <= c))
                    and (s.er > r or (s.er == r and s.ec >= c)) then
                    return s.er, s.ec
                end
            end
            return nil
        end

        for id, node in ref_q:iter_captures(root, buf) do
            local cap = ref_q.captures[id]
            local start = nil
            if cap == "dotroot" then
                start = node:parent() -- the (field) wrapping .Values
            elseif cap == "varroot" then
                local sel = node:parent()
                local operand = sel and sel:field("operand")[1]
                if operand and vim.treesitter.get_node_text(operand, buf) == "$" then
                    start = sel
                end
            end
            if start then
                local path, top = climb(start, buf)
                local parent = top:parent()
                local computed = #path == 0 and parent and parent:type() == "argument_list"
                if not computed then
                    local r, c = top:range()
                    local er, ec = enclosing_close(r, c)
                    if er then
                        refs[#refs + 1] = { path = path, row = er, col = ec }
                    end
                end
            end
        end
    end
    return refs
end

-- Paint hints into the decor-owned anchor.hints namespace. Called from
-- decor.repaint after its own concerns; the namespace is already cleared.
function M.paint(buf, parser)
    local anchor = require("anchor")
    if not anchor.config.hints.enabled then
        return
    end
    local name = vim.api.nvim_buf_get_name(buf)
    if name == "" then
        return
    end
    -- realpath keeps cache keys canonical across symlinked chart dirs
    local path = vim.uv.fs_realpath(name) or vim.fs.normalize(name)
    local chart = require("anchor.detect").chart_root(path)
    if not chart then
        return
    end
    local tbl = M.chart_values(chart)
    if not tbl then
        return
    end

    local max_width = anchor.config.hints.max_width
    local ns = require("anchor.decor")._ns.hints

    -- one extmark per closing delimiter, chunks in source order
    local buckets, order = {}, {}
    for _, ref in ipairs(M.collect_refs(buf, parser)) do
        local key = ref.row .. ":" .. ref.col
        if not buckets[key] then
            buckets[key] = { row = ref.row, col = ref.col, chunks = {} }
            order[#order + 1] = key
        end
        local found, value = M.resolve(tbl, ref.path)
        local chunks = buckets[key].chunks
        if found then
            chunks[#chunks + 1] = { " ≔ " .. M.render(value, max_width), "AnchorHint" }
        else
            chunks[#chunks + 1] = { " ∅", "AnchorHintMissing" }
        end
    end
    for _, key in ipairs(order) do
        local b = buckets[key]
        vim.api.nvim_buf_set_extmark(buf, ns, b.row, b.col, {
            virt_text = b.chunks,
            virt_text_pos = "inline",
        })
    end
end

return M
