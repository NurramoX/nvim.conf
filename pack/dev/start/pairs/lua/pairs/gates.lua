local config = require("pairs.config")

local M = {}

-- One ctx per keypress; lazy fields cache the expensive lookups.
function M.make_ctx()
    local buf = vim.api.nvim_get_current_buf()
    local pos = vim.api.nvim_win_get_cursor(0)
    local line = vim.api.nvim_get_current_line()
    local col = pos[2]
    local before = line:sub(1, col)
    local after = line:sub(col + 1)
    return {
        buf = buf,
        row = pos[1],
        col = col,
        line = line,
        before = before,
        after = after,
        next_char = vim.fn.strcharpart(after, 0, 1),
        prev_char = before == "" and ""
            or vim.fn.strcharpart(before, vim.fn.strchars(before) - 1, 1),
    }
end

function M.bigfile(ctx)
    if ctx._bigfile == nil then
        local cfg = config.options.bigfile
        local lines = vim.api.nvim_buf_line_count(ctx.buf)
        ctx._bigfile = lines > cfg.lines
            or vim.api.nvim_buf_get_offset(ctx.buf, lines) > cfg.bytes
    end
    return ctx._bigfile
end

local function parser_for(ctx)
    if ctx._parser == nil then
        local ok, parser = pcall(vim.treesitter.get_parser, ctx.buf)
        ctx._parser = ok and parser or false
        if ctx._parser then
            -- A ranged parse is what makes the parser create injected child
            -- trees for that range; parse() with no range never does.
            local r = ctx.row - 1
            pcall(ctx._parser.parse, ctx._parser, { r, 0, r, math.max(#ctx.line, 1) })
        end
    end
    return ctx._parser or nil
end

-- Sub-languages that are injection technicalities, not filetypes a pair
-- would be configured for.
local LANG_ALIAS = {
    markdown_inline = "markdown",
    luadoc = "lua",
}

-- Language at the cursor, injection-aware: a lua fence inside markdown
-- resolves to lua. Falls back to the buffer filetype.
function M.lang(ctx)
    if ctx._lang == nil then
        local lang
        if not M.bigfile(ctx) then
            local parser = parser_for(ctx)
            if parser then
                local r, c = ctx.row - 1, math.max(ctx.col - 1, 0)
                local ok, ltree = pcall(parser.language_for_range, parser, { r, c, r, c })
                if ok and ltree then
                    lang = ltree:lang()
                    lang = LANG_ALIAS[lang] or lang
                end
            end
        end
        ctx._lang = lang or vim.bo[ctx.buf].filetype
    end
    return ctx._lang
end

function M.pair_active(ctx, pair)
    if not pair.ft and not pair.nft then
        return true
    end
    local lang = M.lang(ctx)
    if pair.nft and pair.nft[lang] then
        return false
    end
    if pair.ft then
        return pair.ft[lang] == true
    end
    return true
end

local function escaped(ctx)
    local n = 0
    for i = #ctx.before, 1, -1 do
        if ctx.before:sub(i, i) ~= "\\" then
            break
        end
        n = n + 1
    end
    return n % 2 == 1
end

local function whitelist_ok(ctx, pair)
    if ctx.next_char == "" then
        return true
    end
    local pattern = pair.close_before or config.options.close_before
    return ctx.next_char:match(pattern) ~= nil
end

local function is_word(ch)
    -- charclass is multibyte-aware where Lua's %w is byte-bound ASCII.
    return ch ~= "" and vim.fn.charclass(ch) == 2
end

local function alpha_blocked(ctx)
    return is_word(ctx.prev_char) or is_word(ctx.next_char)
end

function M.in_string_or_comment(ctx)
    if ctx._in_str == nil then
        ctx._in_str = false
        if not M.bigfile(ctx) and parser_for(ctx) then
            local ok, node = pcall(vim.treesitter.get_node, {
                bufnr = ctx.buf,
                pos = { ctx.row - 1, math.max(ctx.col - 1, 0) },
                ignore_injections = false,
            })
            while ok and node do
                local t = node:type()
                if t:find("string") or t:find("comment") then
                    ctx._in_str = true
                    break
                end
                node = node:parent()
            end
        end
    end
    return ctx._in_str
end

function M.allow_open(ctx, pair)
    if escaped(ctx) then
        return false
    end
    if not whitelist_ok(ctx, pair) then
        return false
    end
    if pair.quote and (alpha_blocked(ctx) or M.in_string_or_comment(ctx)) then
        return false
    end
    return true
end

return M
