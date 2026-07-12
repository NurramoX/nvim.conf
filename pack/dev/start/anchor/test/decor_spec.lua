-- Decoration tests: pure classifier matrix, then query-driven extmark
-- placement against fixture buffers (needs the yaml/helm parsers installed
-- in ~/.local/share/nvim/site — skips those sections with a notice when
-- absent, so the suite still passes on a cold machine).
-- Run: nvim --clean -l test/decor_spec.lua

local src = debug.getinfo(1, "S").source:sub(2)
local root = vim.fs.dirname(vim.fs.dirname(assert(vim.uv.fs_realpath(src))))
vim.opt.runtimepath:prepend(root)
vim.opt.runtimepath:prepend(vim.fn.expand("~/.local/share/nvim/site"))

local function check(cond, msg)
    if not cond then
        io.stderr:write("FAIL - " .. msg .. "\n")
        os.exit(1)
    end
    print("ok - " .. msg)
end

local anchor = require("anchor")
local decor = require("anchor.decor")

-- lsp = false: house rule, specs never spawn real servers (binaries may
-- exist on this machine)
anchor.setup({ lsp = false })

-- pure: Norway classifier ----------------------------------------------------

for _, s in ipairs({ "yes", "no", "on", "off", "Yes", "No", "ON", "Off", "YES" }) do
    check(decor.is_norway(s), "norway: " .. s)
end
for _, s in ipairs({ "true", "false", "y", "n", "Y", "N", "yesplease", "onion", "nope", "" }) do
    check(not decor.is_norway(s), "not norway: " .. (s == "" and "<empty>" or s))
end

-- pure: tab indentation span ---------------------------------------------------

local s, e = decor.tab_indent_span("\tkey: 1")
check(s == 0 and e == 1, "tab at col 0 flagged")
s, e = decor.tab_indent_span("  \t\t  x: 1")
check(s == 2 and e == 6, "tab run inside space indent: span from first tab to end of ws")
check(decor.tab_indent_span("    x: 1") == nil, "space-only indent is clean")
check(decor.tab_indent_span("x:\t1") == nil, "tab after content is not indentation")
check(decor.tab_indent_span("") == nil, "empty line is clean")

-- parser-gated sections --------------------------------------------------------

if not vim.treesitter.language.add("yaml") then
    print("skip - yaml parser not installed; query sections skipped")
    print("decor_spec: all passed")
    return
end

local function ns_marks(buf, name)
    return vim.api.nvim_buf_get_extmarks(buf, decor._ns[name], 0, -1, { details = true })
end

local function make_buf(lines, ft)
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.api.nvim_set_option_value("filetype", ft, { buf = buf })
    return buf
end

-- yaml fixture: seams, footguns, top keys ---------------------------------------

local ybuf = make_buf({
    "apiVersion: v1",
    "kind: Config",
    "data:",
    "  enabled: yes",
    "  quoted: \"no\"",
    "  nested:",
    "    deep: On",
    "  truthy: true",
    "block: |",
    "  ---",
    "  fake: yes",
    "---",
    "second: doc",
    "flow: {a: off}",
}, "yaml")
check(decor._buffers[ybuf] ~= nil, "FileType yaml attaches the engine")

local seams = ns_marks(ybuf, "seams")
local seam_rows, seam_rules = {}, 0
for _, m in ipairs(seams) do
    seam_rows[m[2]] = true
    if m[4].virt_text then
        seam_rules = seam_rules + 1
    end
end
check(seam_rows[11] and not seam_rows[9], "seam on the real marker, not inside the block scalar")
check(seam_rules == 1, "exactly one full-width rule overlay")

local guns = ns_marks(ybuf, "footguns")
local gun_rows = {}
for _, m in ipairs(guns) do
    gun_rows[m[2]] = true
end
check(gun_rows[3], "unquoted yes flagged")
check(gun_rows[6], "nested unquoted On flagged")
check(gun_rows[13], "flow-pair off flagged")
check(not gun_rows[4], "quoted \"no\" is quiet")
check(not gun_rows[7], "true is quiet")
check(not gun_rows[10], "block-scalar content is quiet")
check(not gun_rows[0], "key position is quiet")

local keys = ns_marks(ybuf, "topkeys")
local key_rows = {}
for _, m in ipairs(keys) do
    key_rows[m[2]] = true
end
for _, row in ipairs({ 0, 1, 2, 8, 12, 13 }) do
    check(key_rows[row], "top-level key emphasized on row " .. row)
end
check(not key_rows[3] and not key_rows[6], "nested keys are not emphasized")

-- tab indentation on its own buffer (tabs break the yaml tree) -------------------

local tbuf = make_buf({ "clean: 1", "\tbad: 2" }, "yaml")
local tguns = ns_marks(tbuf, "footguns")
check(#tguns >= 1 and tguns[1][2] == 1 and tguns[1][3] == 0, "tab indentation flagged")

-- toggles read live ---------------------------------------------------------------

anchor.setup({ decorations = { seams = false } })
decor.repaint(ybuf)
check(#ns_marks(ybuf, "seams") == 0, "seams toggle off clears seam marks")
check(#ns_marks(ybuf, "topkeys") > 0, "other concerns unaffected by the seams toggle")
anchor.setup({})
decor.repaint(ybuf)
check(#ns_marks(ybuf, "seams") > 0, "seams return when re-enabled")

-- helm fixture: template spans + injected yaml concerns ----------------------------

if not vim.treesitter.language.add("helm") then
    print("skip - helm parser not installed; helm section skipped")
else
    local hbuf = make_buf({
        "apiVersion: apps/v1",
        "kind: Deployment",
        "metadata:",
        "  name: {{ include \"app.fullname\" . }}",
        "spec:",
        "  replicas: {{ .Values.replicaCount }}",
        "  {{- if .Values.flag }}",
        "  flag: yes",
        "  {{- end }}",
    }, "helm")
    local spans = ns_marks(hbuf, "template")
    check(#spans == 4, "four {{ … }} spans marked, got " .. #spans)
    for i, m in ipairs(spans) do
        check(m[4].hl_group == "@anchor.template" and m[4].priority == 105,
            ("span %d carries @anchor.template at priority 105"):format(i))
    end
    local hkeys = ns_marks(hbuf, "topkeys")
    local hkrows = {}
    for _, m in ipairs(hkeys) do
        hkrows[m[2]] = true
    end
    check(hkrows[0] and hkrows[1] and hkrows[4], "injected yaml root keys emphasized")
    check(not hkrows[3], "nested injected keys are not")
    local hguns = ns_marks(hbuf, "footguns")
    check(#hguns == 1 and hguns[1][2] == 7, "norway footgun found in injected yaml")
end

-- bigfile valve ---------------------------------------------------------------------

local big = {}
for i = 1, 4101 do
    big[i] = "k" .. i .. ": v"
end
local bbuf = make_buf(big, "yaml")
check(decor._buffers[bbuf] ~= nil, "valved buffer still attaches (cheap)")
check(#ns_marks(bbuf, "topkeys") == 0 and #ns_marks(bbuf, "seams") == 0,
    "no decorations past the bigfile valve")

-- debounced repaint and lifecycle -----------------------------------------------------

-- Marks must APPEAR to pass: an edit can invalidate old extmarks
-- synchronously, but only a fresh requery can create new ones — so this
-- cannot pass with a broken debounce/repaint path.
vim.api.nvim_buf_set_lines(ybuf, 13, 14, false, { "flow: {a: off, b: on}" })
local function row13_guns()
    local n = 0
    for _, m in ipairs(ns_marks(ybuf, "footguns")) do
        if m[2] == 13 then
            n = n + 1
        end
    end
    return n
end
check(row13_guns() < 2, "precondition: fresh footguns not yet painted after the edit")
decor.schedule(ybuf)
local repainted = vim.wait(2000, function()
    return row13_guns() == 2
end, 20)
check(repainted, "debounced repaint requeries: two fresh footguns appear on the edited line")

local state = decor._buffers[ybuf]
check(state.timer ~= nil, "debounce timer exists after scheduling")
vim.api.nvim_buf_delete(ybuf, { force = true })
check(decor._buffers[ybuf] == nil, "wipeout detaches and drops state")
check(state.timer:is_closing(), "debounce timer closed on detach")

print("decor_spec: all passed")
