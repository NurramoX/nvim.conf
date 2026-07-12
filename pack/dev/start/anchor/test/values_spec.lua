-- Values-hint tests: pure parse/resolve/render, then ref extraction and
-- end-to-end hint painting against a fixture chart on disk (parser-gated
-- sections skip with a notice on machines without yaml/helm grammars).
-- Run: nvim --clean -l test/values_spec.lua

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
local values = require("anchor.values")

-- lsp = false: house rule, specs never spawn real servers (binaries may
-- exist on this machine)
anchor.setup({ lsp = false })

-- render is pure regardless of parsers ----------------------------------------

check(values.render(vim.NIL, 40) == "null", "render null")
check(values.render(true, 40) == "true", "render boolean")
check(values.render(3, 40) == "3", "render number")
check(values.render({}, 40) == "{}", "render empty table")
check(values.render({ 1, 2, 3 }, 40) == "[3]", "render list as [n]")
check(values.render({ a = 1 }, 40) == "{…}", "render map as {…}")
check(values.render("line1\nline2", 40) == "line1␤line2", "render newline as ␤")
check(values.render(("x"):rep(50), 40) == ("x"):rep(39) .. "…", "render truncates to max_width")

if not vim.treesitter.language.add("yaml") then
    print("skip - yaml parser not installed; remaining sections skipped")
    print("values_spec: all passed")
    return
end

-- parse ------------------------------------------------------------------------

local tbl = values.parse(table.concat({
    "replicaCount: 3",
    "image:",
    "  repository: nginx",
    "  tag: \"1.25\"",
    "enabled: true",
    "resources: null",
    "list: [a, b]",
    "seq:",
    "  - x",
    "  - y: 2",
    "multi: |",
    "  line1",
    "  line2",
    "scale: 1.5",
    "dup: 1",
    "dup: 2",
}, "\n"))

check(tbl.replicaCount == 3, "parse: integer typed")
check(tbl.image.repository == "nginx", "parse: nested plain string")
check(tbl.image.tag == "1.25", "parse: quoted scalar stays string")
check(tbl.enabled == true, "parse: boolean typed")
check(tbl.resources == vim.NIL, "parse: null becomes vim.NIL")
check(vim.islist(tbl.list) and tbl.list[2] == "b", "parse: flow sequence")
check(tbl.seq[1] == "x" and tbl.seq[2].y == 2, "parse: block sequence with nested map")
check(tbl.multi == "line1\nline2", "parse: block scalar dedented")
check(tbl.scale == 1.5, "parse: float typed")
check(tbl.dup == 2, "parse: duplicate keys last-wins")
check(type(values.parse("")) == "table", "parse: empty source yields a table")
check(type(values.parse(":::: not yaml ::::")) == "table", "parse: garbage yields a table, no crash")

-- resolve ------------------------------------------------------------------------

local found, v = values.resolve(tbl, { "image", "tag" })
check(found and v == "1.25", "resolve: nested hit")
found, v = values.resolve(tbl, {})
check(found and v == tbl, "resolve: empty path is the whole table")
found = values.resolve(tbl, { "image", "missing" })
check(not found, "resolve: missing leaf")
found = values.resolve(tbl, { "replicaCount", "deeper" })
check(not found, "resolve: scalar mid-path")
found, v = values.resolve(tbl, { "resources" })
check(found and v == vim.NIL, "resolve: null leaf counts as found")

-- ref extraction -------------------------------------------------------------------

if not vim.treesitter.language.add("helm") then
    print("skip - helm parser not installed; remaining sections skipped")
    print("values_spec: all passed")
    return
end

local function make_helm_buf(lines, name)
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    if name then
        vim.api.nvim_buf_set_name(buf, name)
    end
    vim.api.nvim_set_option_value("filetype", "helm", { buf = buf })
    return buf
end

local rbuf = make_helm_buf({
    "a: {{ .Values.image.repository }}",
    "b: {{ $.Values.image.tag | quote }}",
    "{{- if .Values.enabled }}",
    "c: 1",
    "{{- end }}",
    "d: {{ index .Values \"weird\" }}",
    "e: {{ .Values }}",
    "f: {{ merge .Values.seq .Values.image }}",
})
local parser = vim.treesitter.get_parser(rbuf, "helm")
parser:parse(true)
local refs = values.collect_refs(rbuf, parser)
local paths = {}
for _, r in ipairs(refs) do
    paths[#paths + 1] = table.concat(r.path, ".")
end
table.sort(paths)
check(#refs == 6, "collect: six static refs (index-computed skipped), got " .. #refs)
check(table.concat(paths, "|") == "|enabled|image|image.repository|image.tag|seq",
    "collect: paths extracted, got " .. table.concat(paths, "|"))

-- end-to-end painting against a fixture chart ----------------------------------------

local tmp = vim.fn.tempname()
vim.fn.mkdir(tmp .. "/chart/templates", "p")
local function write_file(p, content)
    local f = assert(io.open(p, "w"))
    f:write(content)
    f:close()
end
write_file(tmp .. "/chart/Chart.yaml", "name: fixture\n")
write_file(tmp .. "/chart/values.yaml", "replicaCount: 3\nimage:\n  repository: nginx\n")

local hbuf = make_helm_buf({
    "replicas: {{ .Values.replicaCount }}",
    "image: {{ .Values.image.repository }}",
    "oops: {{ .Values.type.o }}",
}, tmp .. "/chart/templates/deployment.yaml")

local decor = require("anchor.decor")
local function hint_marks()
    return vim.api.nvim_buf_get_extmarks(hbuf, decor._ns.hints, 0, -1, { details = true })
end

local marks = hint_marks()
check(#marks == 3, "three hint extmarks, got " .. #marks)
local texts = {}
for _, m in ipairs(marks) do
    texts[m[2]] = m[4].virt_text[1][1] .. "/" .. m[4].virt_text[1][2]
end
check(texts[0] == " ≔ 3/AnchorHint", "resolved int hint, got " .. tostring(texts[0]))
check(texts[1] == " ≔ nginx/AnchorHint", "resolved string hint")
check(texts[2] == " ∅/AnchorHintMissing", "missing path renders ∅")

-- :HelmValues toggle -------------------------------------------------------------------

vim.cmd.HelmValues()
check(#hint_marks() == 0, ":HelmValues off clears hints")
vim.cmd.HelmValues()
check(#hint_marks() == 3, ":HelmValues on repaints hints")

-- values write invalidates and refreshes — via a REAL :w so the watcher's
-- autocmd pattern matching is exercised, not simulated

vim.cmd.edit(tmp .. "/chart/values.yaml")
check(vim.bo.filetype == "yaml.helm-values", "values buffer got the compound ft")
vim.api.nvim_buf_set_lines(0, 0, 1, false, { "replicaCount: 7" })
vim.cmd.write()
local refreshed = vim.wait(2000, function()
    local ms = hint_marks()
    for _, m in ipairs(ms) do
        if m[2] == 0 and m[4].virt_text[1][1] == " ≔ 7" then
            return true
        end
    end
    return false
end, 20)
check(refreshed, "values write refreshes hints via watcher + mtime cache")

-- chart without values file → no hints, not all-∅ --------------------------------------

vim.fn.mkdir(tmp .. "/bare/templates", "p")
write_file(tmp .. "/bare/Chart.yaml", "name: bare\n")
local bbuf = make_helm_buf({ "x: {{ .Values.a }}" }, tmp .. "/bare/templates/x.yaml")
check(#vim.api.nvim_buf_get_extmarks(bbuf, decor._ns.hints, 0, -1, {}) == 0,
    "no values.yaml → no hints")

vim.fn.delete(tmp, "rf")
print("values_spec: all passed")
