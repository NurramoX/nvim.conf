-- Bulb appears/disappears with one and with two clients; a slow empty
-- responder never wipes a legitimate bulb (regression: lspsaga's
-- per-client-handler last-writer-wins); per-client params carry each
-- client's own offset encoding.
local script = debug.getinfo(1, "S").source:sub(2)
local root = vim.fn.fnamemodify(script, ":p:h:h")
vim.opt.runtimepath:prepend(root)
local h = dofile(root .. "/test/helpers.lua")

local lb = require("lightbulb")
lb.setup({ debounce = 20 })

local function line0_actions(params)
    if params.range.start.line == 0 then
        return { { title = "fix it" } }
    end
    return {}
end

-- one client: bulb appears on an action line, disappears elsewhere
local buf = h.make_buf({ "ää fix me", "nothing here", "or here" })
local _, s1 = h.start("srv_actions", buf, { actions = line0_actions })

h.move(buf, 1, 4) -- byte col 4 = past both 2-byte umlauts
local marks = h.wait_marks(buf, lb.ns, 1)
h.eq(1, #marks, "one client: bulb appears on a line with actions")
h.eq(0, marks[1][2], "bulb sits on the cursor line")
h.eq("💡", marks[1][4].sign_text, "bulb renders as sign extmark")

h.move(buf, 2, 0)
marks = h.wait_marks(buf, lb.ns, 0)
h.eq(0, #marks, "one client: bulb disappears on a line without actions")

-- two clients, slow EMPTY responder last: bulb must survive
local _, s2 = h.start("srv_empty_slow", buf, { actions = {}, delay = 80, position_encoding = "utf-8" })
h.move(buf, 1, 4)
vim.wait(2000, function()
    return s2.codeaction_requests >= 1
end, 10)
marks = h.wait_marks(buf, lb.ns, 1, 2000)
h.eq(1, #marks, "two clients: bulb shows although the empty result arrived last")
vim.wait(200)
h.eq(1, #h.marks(buf, lb.ns), "bulb persists after every response has landed")

-- per-client params: utf-16 client and utf-8 client got different characters
-- for the same cursor after multibyte text
h.ok(s1.last_params ~= nil and s2.last_params ~= nil, "both clients received requests")
h.eq(4, s2.last_params.range.start.character, "utf-8 client got byte offsets")
h.eq(2, s1.last_params.range.start.character, "utf-16 client got code-unit offsets")

h.move(buf, 3, 0)
marks = h.wait_marks(buf, lb.ns, 0, 2000)
h.eq(0, #marks, "two clients: both empty clears the bulb")

-- fresh buffer, reversed order: slow ACTIONS responder last, fast empty first
local buf2 = h.make_buf({ "slow fix line", "empty line" })
h.start("srv_actions_slow", buf2, { actions = line0_actions, delay = 80 })
local _, s4 = h.start("srv_empty_fast", buf2, { actions = {} })

h.move(buf2, 1, 0)
vim.wait(2000, function()
    return s4.codeaction_requests >= 1
end, 10)
marks = h.wait_marks(buf2, lb.ns, 1, 2000)
h.eq(1, #marks, "two clients: bulb shows although the actions result arrived last")
h.eq(0, marks[1][2], "bulb on the correct row")

lb.disable()
h.eq(0, #h.marks(buf, lb.ns), "disable clears bulbs everywhere")
h.eq(0, #h.marks(buf2, lb.ns), "disable clears the second buffer too")
h.ok(not h.group_exists(lb.group_name(buf)), "disable removes per-buffer autocmds")
h.ok(not h.group_exists(lb.group_name(buf2)), "disable removes all per-buffer autocmds")

h.finish()
