local M = {}

local defaults = {
    pairs = {
        { "(", ")" },
        { "[", "]" },
        { "{", "}" },
        { "\"", "\"", quote = true },
        { "'", "'", quote = true },
        { "`", "`", quote = true },
        { "```", "```", ft = { "markdown" }, cr = true },
        { "[[", "]]", ft = { "lua" } },
    },
    close_before = "[%s;:,.=)%]}>]",
    bigfile = { lines = 5000, bytes = 1024 * 1024 },
    adopt_blink = true,
    expand_cr = true,
    deletion = true,
}

M.options = nil
M.index = nil

local function last_char(s)
    return vim.fn.strcharpart(s, vim.fn.strchars(s) - 1, 1)
end

local function first_char(s)
    return vim.fn.strcharpart(s, 0, 1)
end

local function to_set(list)
    if not list then
        return nil
    end
    local set = {}
    for _, v in ipairs(list) do
        set[v] = true
    end
    return set
end

local function normalize_pair(entry, i)
    local fmt = "(pairs) pairs[%d]%s"
    assert(type(entry) == "table", fmt:format(i, " must be a table"))
    local open, close = entry[1], entry[2]
    assert(type(open) == "string" and open ~= "", fmt:format(i, "[1] (open) must be a non-empty string"))
    assert(type(close) == "string" and close ~= "", fmt:format(i, "[2] (close) must be a non-empty string"))
    local quote = entry.quote == true
    local cr = entry.cr
    if cr == nil then
        cr = not quote
    end
    return {
        open = open,
        close = close,
        quote = quote,
        cr = cr,
        ft = to_set(entry.ft),
        nft = to_set(entry.nft),
        close_before = entry.close_before,
    }
end

local function build_index(pairs_list)
    local index = {
        pairs = pairs_list,
        by_open_last = {},
        by_close_first = {},
        triggers = {},
        needs_lang = false,
    }
    for _, p in ipairs(pairs_list) do
        local ok = last_char(p.open)
        local ck = first_char(p.close)
        index.by_open_last[ok] = index.by_open_last[ok] or {}
        table.insert(index.by_open_last[ok], p)
        index.by_close_first[ck] = index.by_close_first[ck] or {}
        table.insert(index.by_close_first[ck], p)
        index.triggers[ok] = true
        index.triggers[ck] = true
        if p.ft or p.nft then
            index.needs_lang = true
        end
    end
    for _, bucket in pairs(index.by_open_last) do
        table.sort(bucket, function(a, b)
            return #a.open > #b.open
        end)
    end
    for _, bucket in pairs(index.by_close_first) do
        table.sort(bucket, function(a, b)
            return #a.close > #b.close
        end)
    end
    return index
end

function M.set(opts)
    opts = opts or {}
    local merged = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts)
    -- The pair list is replaced wholesale, never merged index-wise; `false`
    -- entries let users copy the defaults and drop individual pairs.
    merged.pairs = opts.pairs or vim.deepcopy(defaults.pairs)
    local normalized = {}
    for i, entry in ipairs(merged.pairs) do
        if entry ~= false then
            table.insert(normalized, normalize_pair(entry, i))
        end
    end
    merged.pairs = normalized
    M.options = merged
    M.index = build_index(normalized)
end

function M.is_set()
    return M.options ~= nil
end

return M
