-- Pure logic: cursor->path resolution, statusline escaping, segment
-- construction and width-budgeted winbar string building. No state.

local M = {}

-- Map control characters to spaces (they render as raw control chars in a
-- winbar otherwise). Applied before width measurement and before escaping.
function M.sanitize(s)
    return (s:gsub("[\n\r\t]", " "))
end

-- '%' is live statusline syntax ('%{...}' executes VimL on redraw); escape
-- by doubling, never by stripping. Returns a new string, never mutates input.
function M.escape(s)
    return (M.sanitize(s):gsub("%%", "%%%%"))
end

local function contains(range, line0)
    return line0 >= range.start.line and line0 <= range["end"].line
end

-- Hierarchical DocumentSymbol[] walk. Linear scan over siblings (the LSP
-- spec does not guarantee sibling order; binary search fails on unsorted
-- servers). Containment uses the full `range`, never `selectionRange`.
local function walk(nodes, line0, out)
    for _, node in ipairs(nodes) do
        if node.range and contains(node.range, line0) then
            out[#out + 1] = { name = node.name, kind = node.kind }
            if type(node.children) == "table" then
                walk(node.children, line0, out)
            end
            return
        end
    end
end

-- Flat SymbolInformation[]: no children, so pick the innermost containing
-- symbol (latest start line, then narrowest) and render container + symbol.
local function resolve_flat(symbols, line0)
    local best
    for _, sym in ipairs(symbols) do
        local range = sym.location and sym.location.range
        if range and contains(range, line0) then
            if best == nil then
                best = sym
            else
                local br = best.location.range
                if range.start.line > br.start.line
                    or (range.start.line == br.start.line and range["end"].line < br["end"].line) then
                    best = sym
                end
            end
        end
    end
    if best == nil then
        return {}
    end
    local path = {}
    if type(best.containerName) == "string" and best.containerName ~= "" then
        path[#path + 1] = { name = best.containerName, kind = 5 }
    end
    path[#path + 1] = { name = best.name, kind = best.kind }
    return path
end

-- symbols: raw documentSymbol result (either shape); line0: 0-based line.
-- Returns the symbol path as a list of { name, kind }.
function M.resolve(symbols, line0)
    if type(symbols) ~= "table" or symbols[1] == nil then
        return {}
    end
    if symbols[1].location ~= nil then
        return resolve_flat(symbols, line0)
    end
    local out = {}
    walk(symbols, line0, out)
    return out
end

-- Split a normalized file path into folder/file segments:
-- up to `folder_level` parent directories, then the filename.
function M.file_segments(path, folder_level)
    local out = {}
    local parts = vim.split(path, "/", { plain = true, trimempty = true })
    if #parts == 0 then
        return out
    end
    local first_dir = math.max(1, #parts - folder_level)
    for i = first_dir, #parts - 1 do
        out[#out + 1] = { text = parts[i], hl = "BreadcrumbsFolder" }
    end
    out[#out + 1] = { text = parts[#parts], hl = "BreadcrumbsFile" }
    return out
end

-- Map a resolved path to renderable segments using a kind table.
function M.symbol_segments(path, kind_table)
    local out = {}
    for _, node in ipairs(path) do
        local kind_name = vim.lsp.protocol.SymbolKind[node.kind]
        local def = kind_table[node.kind]
        out[#out + 1] = {
            text = tostring(node.name),
            icon = def and def.icon or nil,
            hl = type(kind_name) == "string" and ("BreadcrumbsKind" .. kind_name) or "WinBar",
        }
    end
    return out
end

-- Build the winbar string from segments, head-truncating with an ellipsis
-- when the display width exceeds opts.max_width. Width is measured on the
-- raw text (icon + sanitized name) BEFORE '%' doubling and '%#..#' markup.
function M.build(segments, opts)
    if #segments == 0 then
        return ""
    end
    local sep_raw = M.sanitize(opts.separator or " › ")
    local sep_width = vim.api.nvim_strwidth(sep_raw)
    local budget = opts.max_width or math.huge

    local raws, widths = {}, {}
    local total = sep_width * (#segments - 1)
    for i, seg in ipairs(segments) do
        raws[i] = (seg.icon or "") .. M.sanitize(seg.text)
        widths[i] = vim.api.nvim_strwidth(raws[i])
        total = total + widths[i]
    end

    local first = 1
    local truncated = false
    while total > budget and first < #segments do
        total = total - widths[first] - sep_width
        if not truncated then
            truncated = true
            total = total + 1 + sep_width
        end
        first = first + 1
    end

    local sep = "%#BreadcrumbsSep#" .. sep_raw:gsub("%%", "%%%%") .. "%*"
    local parts = {}
    if truncated then
        parts[#parts + 1] = "%#BreadcrumbsSep#…%*"
    end
    for i = first, #segments do
        parts[#parts + 1] = "%#" .. segments[i].hl .. "#" .. raws[i]:gsub("%%", "%%%%") .. "%*"
    end
    return table.concat(parts, sep)
end

return M
