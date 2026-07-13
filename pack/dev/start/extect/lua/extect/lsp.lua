-- LSP provider: textDocument/selectionRange, sync with a short timeout so
-- the press stays a press, cached per (buf, changedtick, position) so
-- re-pressing from the same spot never re-asks.

local M = {}

-- Encoded character offset → byte col, clamped to the line.
function M.to_byte(line, character, encoding)
    if character <= 0 then
        return 0
    end
    return vim.str_byteindex(line, encoding, character, false)
end

-- Pure: a linked SelectionRange chain ({ range, parent? }) → byte ranges.
-- get_line(row) must return the line's text ("" past EOF).
function M.chain_to_ranges(chain, get_line, encoding)
    local out = {}
    local node = chain
    while node and #out < 64 do
        local r = node.range
        out[#out + 1] = {
            r.start.line,
            M.to_byte(get_line(r.start.line), r.start.character, encoding),
            r["end"].line,
            M.to_byte(get_line(r["end"].line), r["end"].character, encoding),
            src = "lsp",
        }
        node = node.parent
    end
    return out
end

local cache = {}

function M.candidates(buf, sel, timeout_ms)
    local key = table.concat({ buf, vim.b[buf].changedtick, sel[1], sel[2] }, ":")
    if cache.key == key then
        return cache.ranges
    end
    local function get_line(row)
        return vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""
    end
    local out = {}
    local clients = vim.lsp.get_clients({ bufnr = buf, method = "textDocument/selectionRange" })
    for _, client in ipairs(clients) do
        local line = get_line(sel[1])
        local params = {
            textDocument = vim.lsp.util.make_text_document_params(buf),
            positions = {
                {
                    line = sel[1],
                    character = vim.str_utfindex(line, client.offset_encoding, math.min(sel[2], #line), false),
                },
            },
        }
        local resp = client:request_sync("textDocument/selectionRange", params, timeout_ms, buf)
        local chain = resp and not resp.err and resp.result and resp.result[1]
        if chain then
            vim.list_extend(out, M.chain_to_ranges(chain, get_line, client.offset_encoding))
        end
    end
    cache = { key = key, ranges = out }
    return out
end

return M
