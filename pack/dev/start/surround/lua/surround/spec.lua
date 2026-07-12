-- Surrounding vocabulary and identifier -> spec resolution.
--
-- Each entry has an `input` (used to FIND a surrounding for delete/change) and
-- an `output` (used to ADD a surrounding). Both may be a table or a function
-- (functions prompt the user and are resolved to a concrete value).
--
-- An `input` is a "composed pattern": an array whose last element is the
-- extraction pattern (Lua pattern with `()` position captures marking where the
-- inner content begins/ends); earlier elements narrow the outer span, and any
-- element may itself be an array of alternative patterns.
local M = {}

function M.user_input(prompt)
    local ok, res = pcall(vim.fn.input, { prompt = prompt .. ": " })
    if not ok then
        return nil
    end
    return res
end

local function prompt(label)
    return M.user_input(label)
end

M.builtin = {
    -- Brackets: open pads inner edges, close is tight. The open `input`
    -- extraction places its captures inside the `%s*`, so delete/change strip
    -- the padding.
    ["("] = { input = { "%b()", "^.%s*().-()%s*.$" }, output = { left = "( ", right = " )" } },
    [")"] = { input = { "%b()", "^.().*().$" }, output = { left = "(", right = ")" } },
    ["["] = { input = { "%b[]", "^.%s*().-()%s*.$" }, output = { left = "[ ", right = " ]" } },
    ["]"] = { input = { "%b[]", "^.().*().$" }, output = { left = "[", right = "]" } },
    ["{"] = { input = { "%b{}", "^.%s*().-()%s*.$" }, output = { left = "{ ", right = " }" } },
    ["}"] = { input = { "%b{}", "^.().*().$" }, output = { left = "{", right = "}" } },
    ["<"] = { input = { "%b<>", "^.%s*().-()%s*.$" }, output = { left = "< ", right = " >" } },
    [">"] = { input = { "%b<>", "^.().*().$" }, output = { left = "<", right = ">" } },

    -- Aliases (input side only): any bracket / any quote.
    ["b"] = { input = { { "%b()", "%b[]", "%b{}" }, "^.().*().$" }, output = { left = "(", right = ")" } },
    ["q"] = { input = { { "'.-'", '".-"', "`.-`" }, "^.().*().$" }, output = { left = '"', right = '"' } },

    -- Interactive: arbitrary multi-char delimiters.
    ["?"] = {
        input = function()
            local left = prompt("Left surrounding")
            if left == nil or left == "" then
                return nil
            end
            local right = prompt("Right surrounding")
            if right == nil or right == "" then
                return nil
            end
            return { vim.pesc(left) .. "().-()" .. vim.pesc(right) }
        end,
        output = function()
            local left = prompt("Left surrounding")
            if left == nil then
                return nil
            end
            local right = prompt("Right surrounding")
            if right == nil then
                return nil
            end
            return { left = left, right = right }
        end,
    },

    -- Function call: name + balanced parens.
    ["f"] = {
        input = { "%f[%w_%.][%w_%.]+%b()", "^.-%(().*()%)$" },
        output = function()
            local name = prompt("Function name")
            if name == nil then
                return nil
            end
            return { left = name .. "(", right = ")" }
        end,
    },

    -- Tag: `<name attrs>...</name>` matched via a back-reference to the name.
    ["t"] = {
        input = { "<(%w-)%f[^<%w][^<>]->.-</%1>", "^<.->().*()</[^/]->$" },
        output = function()
            local tag = prompt("Tag")
            if tag == nil then
                return nil
            end
            local name = tag:match("^%S*")
            return { left = "<" .. tag .. ">", right = "</" .. name .. ">" }
        end,
    },
}

-- Any other single character surrounds with itself on both sides.
local function default_spec(char, kind)
    if kind == "output" then
        return { left = char, right = char }
    end
    return { vim.pesc(char) .. "().-()" .. vim.pesc(char) }
end

-- Resolve identifier `char` to a concrete spec for `kind` ("input"|"output").
-- Prompt callables (t/f/?) run here; returns nil if the user aborts.
function M.resolve(char, kind)
    local entry = M.builtin[char]
    local res = entry and entry[kind]
    if res == nil then
        res = default_spec(char, kind)
    end
    if vim.is_callable(res) then
        return res()
    end
    return vim.deepcopy(res)
end

return M
