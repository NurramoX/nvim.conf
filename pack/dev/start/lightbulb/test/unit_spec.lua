-- Pure-logic tests: results-map reduction, icon validation, diagnostic
-- conversion contract, per-client params encoding, render/config matrix.
local script = debug.getinfo(1, "S").source:sub(2)
local root = vim.fn.fnamemodify(script, ":p:h:h")
vim.opt.runtimepath:prepend(root)
local h = dofile(root .. "/test/helpers.lua")

local lb = require("lightbulb")

-- setup + config merge
lb.setup({ debounce = 10 })
h.ok(lb.is_configured(), "setup marks module configured")
h.eq(10, lb.get_config().debounce, "user opts merged over defaults")
h.eq("💡", lb.get_config().icon, "untouched defaults preserved")
h.eq({ clients = {}, ft = {} }, lb.get_config().ignore, "nested defaults preserved")
local hl = vim.api.nvim_get_hl(0, { name = "LightBulbSign", link = true })
h.eq("DiagnosticSignHint", hl.link, "LightBulbSign default-linked to DiagnosticSignHint")

-- results-map reduction (regression: lspsaga last-writer-wins)
h.eq(true, lb.has_actions({ [1] = { result = { { title = "x" } } }, [2] = { result = {} } }),
    "any non-empty result yields a bulb")
h.eq(true, lb.has_actions({ [2] = { result = {} }, [7] = { result = { { command = "c" } } } }),
    "reduction is order/key independent")
h.eq(false, lb.has_actions({ [1] = { err = { code = 1 }, result = nil }, [2] = { result = {} } }),
    "error entries count as no actions")
h.eq(false, lb.has_actions({ [1] = { err = { code = 1 }, result = { { title = "x" } } } }),
    "entries carrying an error are ignored even with a result")
h.eq(false, lb.has_actions({ [1] = { result = {} } }), "all-empty results yield no bulb")
h.eq(false, lb.has_actions({}), "empty map yields no bulb")
h.eq(false, lb.has_actions(nil), "nil map yields no bulb")

-- icon validation (sign_text max 2 display cells)
h.ok((pcall(lb.validate_icon, "💡")), "2-cell emoji icon accepted")
h.ok((pcall(lb.validate_icon, "A")), "1-cell icon accepted (extmark pads it)")
h.ok(not (pcall(lb.validate_icon, "abc")), "3-cell icon rejected")
h.ok(not (pcall(lb.validate_icon, "")), "empty icon rejected")
h.ok(not (pcall(lb.validate_icon, 42)), "non-string icon rejected")
h.ok(not (pcall(lb.setup, { icon = "xyz" })), "setup rejects invalid icon")
h.eq("💡", lb.get_config().icon, "failed setup leaves previous config intact")

-- diagnostic conversion contract (regression: lspsaga's +1 off-by-one)
local converted = vim.lsp.diagnostic.from({
    { lnum = 4, col = 2, end_lnum = 4, end_col = 7, severity = vim.diagnostic.severity.WARN, message = "m" },
})
h.eq(4, converted[1].range.start.line, "vim.Diagnostic.lnum maps to LSP line with no offset")
h.eq(4, converted[1].range["end"].line, "end_lnum maps with no offset")
h.eq(2, converted[1].severity, "severity converted to LSP scale")

-- per-client params: encoding actually plumbed through (regression:
-- lspsaga builds params once with the first client's encoding)
local buf = h.make_buf({ "ä x", "plain" })
vim.api.nvim_win_set_cursor(0, { 1, 2 }) -- byte col 2 = just past the 2-byte "ä"
local p8 = lb.make_params({ offset_encoding = "utf-8" }, buf, 0)
local p16 = lb.make_params({ offset_encoding = "utf-16" }, buf, 0)
h.eq(2, p8.range.start.character, "utf-8 client sees byte offset")
h.eq(1, p16.range.start.character, "utf-16 client sees code-unit offset")
h.ok(p8.range.start.character ~= p16.range.start.character,
    "same cursor produces per-encoding characters")
h.eq(vim.lsp.protocol.CodeActionTriggerKind.Automatic, p8.context.triggerKind,
    "context uses Automatic trigger kind")

-- context diagnostics come from the requested row only, 0-based
local diag_ns = vim.api.nvim_create_namespace("lightbulb-test-diag")
vim.diagnostic.set(diag_ns, buf, {
    { lnum = 0, col = 0, end_lnum = 0, end_col = 1, message = "d", severity = vim.diagnostic.severity.HINT },
})
local with_diag = lb.make_params({ offset_encoding = "utf-16" }, buf, 0)
h.eq(1, #with_diag.context.diagnostics, "cursor-line diagnostics included in context")
h.eq(0, with_diag.context.diagnostics[1].range.start.line, "context diagnostic line stays 0-based")
local other_row = lb.make_params({ offset_encoding = "utf-16" }, buf, 1)
h.eq(0, #other_row.context.diagnostics, "other rows contribute no diagnostics")

-- render config matrix (sign / virtual_text extmark details)
local rbuf = h.make_buf({ "one", "two", "three" })

lb.setup({ debounce = 10 }) -- defaults: sign only
lb.render(rbuf, 1)
local marks = h.marks(rbuf, lb.ns)
h.eq(1, #marks, "sign-only: one extmark")
h.eq(1, marks[1][2], "extmark sits on the requested 0-based row")
h.eq("💡", marks[1][4].sign_text, "sign_text carries the icon")
h.eq("LightBulbSign", marks[1][4].sign_hl_group, "sign_hl_group applied")
h.eq(40, marks[1][4].priority, "default priority 40")
h.eq(nil, marks[1][4].virt_text, "sign-only: no virt_text")

lb.setup({ debounce = 10, sign = false, virtual_text = true })
lb.render(rbuf, 1)
marks = h.marks(rbuf, lb.ns)
h.eq(1, #marks, "virt-only: previous mark replaced, one extmark")
h.eq(nil, marks[1][4].sign_text, "virt-only: no sign_text")
h.eq("💡", marks[1][4].virt_text[1][1], "virt_text carries the icon")
h.eq("eol", marks[1][4].virt_text_pos, "virt_text rendered at eol")

lb.setup({ debounce = 10, sign = true, virtual_text = true, priority = 77, icon = "A" })
lb.render(rbuf, 2)
marks = h.marks(rbuf, lb.ns)
h.eq(1, #marks, "both: one extmark")
h.eq("A ", marks[1][4].sign_text, "1-cell icon padded to 2 cells by nvim")
h.eq("A", marks[1][4].virt_text[1][1], "virt_text keeps the raw icon")
h.eq(77, marks[1][4].priority, "configured priority applied")

lb.setup({ debounce = 10, sign = false, virtual_text = false })
lb.render(rbuf, 0)
h.eq(0, #h.marks(rbuf, lb.ns), "nothing rendered when both renderers are off")

-- clamp: out-of-range row never raises (buffer shrank mid-flight)
lb.setup({ debounce = 10 })
h.ok((pcall(lb.render, rbuf, 99)), "render past end of buffer does not raise")
h.eq(0, #h.marks(rbuf, lb.ns), "render past end of buffer places nothing")
h.ok((pcall(lb.render, rbuf, -1)), "negative row does not raise")

lb.render(rbuf, 0)
h.eq(1, #h.marks(rbuf, lb.ns), "render works after clamped calls")
lb.clear(rbuf)
h.eq(0, #h.marks(rbuf, lb.ns), "clear empties the namespace")

lb.disable()
h.finish()
