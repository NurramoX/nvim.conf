-- Go extras: a declaration also offers the union with its contiguous
-- preceding comments — the step that selects a func with its doc comment.

local M = {}

local decls = {
    function_declaration = true,
    method_declaration = true,
    type_declaration = true,
    const_declaration = true,
    var_declaration = true,
}

function M.extras(node, buf)
    if not decls[node:type()] then
        return nil
    end
    local top = node:range()
    local _, _, der, dec = node:range()
    local first
    local prev = node:prev_sibling()
    while prev and prev:type() == "comment" do
        local csr, _, cer = prev:range()
        if top - cer > 1 then
            break
        end
        first = prev
        top = csr
        prev = prev:prev_sibling()
    end
    if not first then
        return nil
    end
    local fsr, fsc = first:range()
    return { { fsr, fsc, der, dec, src = "lang" } }
end

return M
