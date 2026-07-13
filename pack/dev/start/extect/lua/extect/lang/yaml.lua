-- YAML extras: a block scalar also offers its content without the |/>
-- indicator line. Structural steps (scalar → pair → block → document)
-- come from plain ascent.

local M = {}

function M.extras(node, buf)
    if node:type() ~= "block_scalar" then
        return nil
    end
    local sr, _, er, ec = node:range()
    if er <= sr then
        return nil
    end
    local r = require("extect.ts").trimmed(buf, sr + 1, 0, er, ec)
    if r then
        r.src = "lang"
        return { r }
    end
end

return M
