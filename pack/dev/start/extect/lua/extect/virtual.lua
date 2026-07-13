-- Synthesized non-node steps: the word under the cursor and the trimmed
-- current line. These make the first press and the line-level step feel
-- like IntelliJ instead of tree-literal.

local M = {}

-- The \k-run in `line` covering byte col; nil when col is not on one.
-- Uses 'iskeyword', so per-filetype keyword definitions apply.
function M.word_at(line, col)
    local init = 0
    while init <= #line do
        local m = vim.fn.matchstrpos(line, "\\k\\+", init)
        local s, e = m[2], m[3]
        if s == -1 or s > col then
            return nil
        end
        if col < e then
            return s, e
        end
        init = e
    end
end

-- First and last non-whitespace byte cols of `line` (end-exclusive); nil
-- for blank lines.
function M.trimmed_line(line)
    local s = line:find("[^%s]")
    if not s then
        return nil
    end
    local e = line:find("[^%s]%s*$")
    return s - 1, e
end

function M.candidates(buf, sel)
    local out = {}
    local line = vim.api.nvim_buf_get_lines(buf, sel[1], sel[1] + 1, true)[1]
    local ws, we = M.word_at(line, math.min(sel[2], math.max(#line - 1, 0)))
    if ws then
        out[#out + 1] = { sel[1], ws, sel[1], we, src = "virtual" }
    end
    local ts, te = M.trimmed_line(line)
    if ts then
        out[#out + 1] = { sel[1], ts, sel[1], te, src = "virtual" }
    end
    return out
end

return M
