-- Treesitter provider: named-node ascent from the selection, one hop out
-- of an injected tree into the host, plus two kinds of synthesized steps
-- per node — the trimmed interior between anonymous delimiter tokens, and
-- whatever the node's language module adds.

local M = {}

local lang_mods = {}
local function lang_mod(lang)
    if lang_mods[lang] == nil then
        local ok, mod = pcall(require, "extect.lang." .. lang)
        lang_mods[lang] = ok and mod or false
    end
    return lang_mods[lang] or nil
end

-- Whitespace-trimmed sub-range of the given span; nil when all whitespace.
function M.trimmed(buf, sr, sc, er, ec)
    local ok, lines = pcall(vim.api.nvim_buf_get_text, buf, sr, sc, er, ec, {})
    if not ok or #lines == 0 then
        return nil
    end
    local fi, fc
    for i, l in ipairs(lines) do
        local s = l:find("[^%s]")
        if s then
            fi, fc = i, s - 1
            break
        end
    end
    if not fi then
        return nil
    end
    local li, lc
    for i = #lines, 1, -1 do
        local p = lines[i]:find("[^%s]%s*$")
        if p then
            li, lc = i, p
            break
        end
    end
    return {
        sr + fi - 1,
        fi == 1 and sc + fc or fc,
        sr + li - 1,
        li == 1 and sc + lc or lc,
        src = "virtual",
    }
end

-- A node whose first and last children are both anonymous tokens (quotes,
-- parens, braces, if/end pairs...) also offers its trimmed interior: string
-- content without quotes, args without parens, block contents.
local function interior(buf, node)
    local count = node:child_count()
    if count < 2 then
        return nil
    end
    local first = node:child(0)
    local last = node:child(count - 1)
    if first:named() or last:named() then
        return nil
    end
    local _, _, fer, fec = first:range()
    local lsr, lsc = last:range()
    if lsr < fer or (lsr == fer and lsc <= fec) then
        return nil
    end
    return M.trimmed(buf, fer, fec, lsr, lsc)
end

local function ascend(buf, node, out, extras)
    while node do
        local sr, sc, er, ec = node:range()
        out[#out + 1] = { sr, sc, er, ec, src = "ts" }
        local inner = interior(buf, node)
        if inner then
            out[#out + 1] = inner
        end
        if extras then
            local more = extras(node, buf)
            if more then
                vim.list_extend(out, more)
            end
        end
        node = node:parent()
    end
end

function M.candidates(buf, sel)
    local ok, parser = pcall(vim.treesitter.get_parser, buf, nil, { error = false })
    if not ok or not parser then
        return {}
    end
    parser:parse(true)
    local r4 = { sel[1], sel[2], sel[3], sel[4] }
    local phases = { { tree = parser:language_for_range(r4), opts = { ignore_injections = false } } }
    if phases[1].tree ~= parser then
        phases[#phases + 1] = { tree = parser, opts = { ignore_injections = true } }
    end
    local out = {}
    for _, phase in ipairs(phases) do
        local node = parser:named_node_for_range(r4, phase.opts)
        if node then
            local mod = lang_mod(phase.tree:lang())
            ascend(buf, node, out, mod and mod.extras or nil)
        end
    end
    return out
end

return M
