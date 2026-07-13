-- Pure range algebra. A range is { sr, sc, er, ec }: 0-indexed rows, byte
-- cols, end-exclusive (treesitter convention), plus an optional `src` tag.

local M = {}

function M.is_empty(r)
    return r[1] == r[3] and r[2] == r[4]
end

function M.eq(a, b)
    return a[1] == b[1] and a[2] == b[2] and a[3] == b[3] and a[4] == b[4]
end

-- a contains b, not necessarily strictly.
function M.contains(a, b)
    local starts = a[1] < b[1] or (a[1] == b[1] and a[2] <= b[2])
    local ends = a[3] > b[3] or (a[3] == b[3] and a[4] >= b[4])
    return starts and ends
end

function M.strictly_contains(a, b)
    return M.contains(a, b) and not M.eq(a, b)
end

-- Clamp to the buffer and fold the trailing (er, 0) form down to the end
-- of the previous line, so every non-empty range ends on a real char.
-- linelen(row) must return the byte length of the 0-indexed row.
function M.normalize(r, nlines, linelen)
    local sr, sc, er, ec = r[1], r[2], r[3], r[4]
    if sr < 0 then
        sr, sc = 0, 0
    end
    if sr >= nlines then
        return nil
    end
    sc = math.max(0, math.min(sc, linelen(sr)))
    if er >= nlines then
        er, ec = nlines - 1, linelen(nlines - 1)
    else
        ec = math.min(ec, linelen(er))
    end
    if ec == 0 and er > sr then
        er = er - 1
        ec = linelen(er)
    end
    if er < sr or (er == sr and ec < sc) then
        return nil
    end
    return { sr, sc, er, ec, src = r.src }
end

-- Smallest candidate strictly containing sel; ties break to the earlier
-- start (equal size + equal start means the same range, so the winner is
-- unique). offset(row, col) must return an absolute byte position.
function M.pick(candidates, sel, offset)
    local best, best_size, best_start
    for _, r in ipairs(candidates) do
        if M.strictly_contains(r, sel) then
            local start = offset(r[1], r[2])
            local size = offset(r[3], r[4]) - start
            if not best or size < best_size or (size == best_size and start < best_start) then
                best, best_size, best_start = r, size, start
            end
        end
    end
    return best
end

return M
