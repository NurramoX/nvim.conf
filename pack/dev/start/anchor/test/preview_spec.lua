-- Preview tests: pure argv construction, then the live split lifecycle
-- end-to-end against a fake helm shim on PATH (test/bin/helm) — spawn,
-- render, live refresh on chart writes, error surface, teardown.
-- Run: nvim --clean -l test/preview_spec.lua

local src = debug.getinfo(1, "S").source:sub(2)
local root = vim.fs.dirname(vim.fs.dirname(assert(vim.uv.fs_realpath(src))))
vim.opt.runtimepath:prepend(root)
vim.env.PATH = root .. "/test/bin:" .. vim.env.PATH

local function check(cond, msg)
    if not cond then
        io.stderr:write("FAIL - " .. msg .. "\n")
        os.exit(1)
    end
    print("ok - " .. msg)
end

local anchor = require("anchor")
local preview = require("anchor.preview")

anchor.setup({ preview = { debounce_ms = 30 }, lsp = false })

-- pure: argv construction -------------------------------------------------------

local args = preview.build_args("/repo/chart", "/repo/chart/templates/deployment.yaml")
check(table.concat(args, " ") == "helm template . --show-only templates/deployment.yaml",
    "argv: template file renders alone via --show-only")
args = preview.build_args("/repo/chart", "/repo/chart/templates/nested/svc.yml")
check(args[5] == "templates/nested/svc.yml", "argv: nested template path stays chart-relative")
args = preview.build_args("/repo/chart", "/repo/chart/values.yaml")
check(#args == 3, "argv: values.yaml renders the whole chart")
args = preview.build_args("/repo/chart", "/repo/chart/templates/_helpers.tpl")
check(#args == 3, "argv: helpers tpl renders the whole chart")

-- fixture chart ------------------------------------------------------------------

local tmp = vim.fn.tempname()
vim.fn.mkdir(tmp .. "/chart/templates", "p")
local function write_file(p, content)
    local f = assert(io.open(p, "w"))
    f:write(content)
    f:close()
end
write_file(tmp .. "/chart/Chart.yaml", "name: fixture\n")
write_file(tmp .. "/chart/values.yaml", "replicaCount: 3\n")
write_file(tmp .. "/chart/templates/deployment.yaml", "kind: Deployment\n")

vim.cmd.edit(tmp .. "/chart/templates/deployment.yaml")

-- open, render, argv-through ------------------------------------------------------

vim.cmd.HelmPreview()
local st = preview._get_state()
check(st ~= nil and vim.api.nvim_win_is_valid(st.win), "preview split opens")
check(vim.bo[st.buf].filetype == "yaml" and vim.bo[st.buf].buftype == "nofile",
    "preview buffer is a yaml scratch")
check(vim.api.nvim_get_current_win() ~= st.win, "focus stays in the template")

local function preview_text()
    if not preview._get_state() then
        return ""
    end
    return table.concat(vim.api.nvim_buf_get_lines(preview._get_state().buf, 0, -1, false), "\n")
end
local rendered = vim.wait(3000, function()
    return preview_text():match("rendered%-by: fake%-helm") ~= nil
end, 20)
check(rendered, "fake helm output lands in the split")
check(preview_text():match("%-%-show%-only templates/deployment%.yaml") ~= nil,
    "argv reached helm with --show-only for the current template")
check(preview_text():match("v: replicaCount: 3") ~= nil, "values content flows through the render")
check(vim.bo[st.buf].modifiable == false, "preview buffer is read-only between renders")

-- live refresh on a chart write ------------------------------------------------------

write_file(tmp .. "/chart/values.yaml", "replicaCount: 9\n")
vim.api.nvim_exec_autocmds("BufWritePost", { pattern = tmp .. "/chart/values.yaml" })
local refreshed = vim.wait(3000, function()
    return preview_text():match("v: replicaCount: 9") ~= nil
end, 20)
check(refreshed, "write inside the chart re-renders the preview")

write_file(tmp .. "/outside.yaml", "x: 1\n")
local gen_before = preview._get_state().generation
vim.api.nvim_exec_autocmds("BufWritePost", { pattern = tmp .. "/outside.yaml" })
vim.wait(200)
check(preview._get_state().generation == gen_before, "write outside the chart does not re-render")

-- toggle teardown ----------------------------------------------------------------------

local closed_state = preview._get_state()
vim.cmd.HelmPreview()
check(preview._get_state() == nil, "toggle closes and drops state")
check(not vim.api.nvim_win_is_valid(closed_state.win), "preview window closed")
if closed_state.timer then
    check(closed_state.timer:is_closing(), "debounce timer closed on teardown")
end
check(vim.fn.exists("#anchorpreview") == 0, "anchorpreview augroup deleted")

-- reopen works, error path surfaces stderr ------------------------------------------------

vim.env.ANCHOR_TEST_HELM_FAIL = "1"
vim.cmd.HelmPreview()
local failed = vim.wait(3000, function()
    return preview_text():match("helm template failed %(exit 1%)") ~= nil
end, 20)
check(failed, "nonzero exit surfaces the failure header")
check(preview_text():match("YAML parse error") ~= nil, "stderr lands in the split")
vim.env.ANCHOR_TEST_HELM_FAIL = nil

-- retarget: opening from another chart replaces the preview -------------------------------

vim.fn.mkdir(tmp .. "/other/templates", "p")
write_file(tmp .. "/other/Chart.yaml", "name: other\n")
write_file(tmp .. "/other/values.yaml", "flag: true\n")
write_file(tmp .. "/other/templates/cm.yaml", "kind: ConfigMap\n")
vim.cmd.edit(tmp .. "/other/templates/cm.yaml")
vim.cmd.HelmPreview()
local other_real = vim.uv.fs_realpath(tmp .. "/other")
local retargeted = vim.wait(3000, function()
    local s = preview._get_state()
    return s ~= nil and s.chart == other_real and preview_text():match("v: flag: true") ~= nil
end, 20)
check(retargeted, "invoking from another chart retargets the single preview")

preview.close()
check(preview._get_state() == nil, "explicit close is idempotent and final")
preview.close()

-- regression: a slow chart's in-flight render must not land in the buffer
-- after a retarget (state-identity guard; counters alone collide at 1)

write_file(tmp .. "/chart/.slow", "")
vim.cmd.edit(tmp .. "/chart/templates/deployment.yaml")
vim.cmd.HelmPreview()
vim.wait(120)
vim.cmd.edit(tmp .. "/other/templates/cm.yaml")
vim.cmd.HelmPreview()
local fast = vim.wait(3000, function()
    return preview_text():match("v: flag: true") ~= nil
end, 20)
check(fast, "retarget renders the fast chart while the slow one is in flight")
vim.wait(1500)
check(preview_text():match("v: flag: true") ~= nil
    and preview_text():match("replicaCount") == nil,
    "slow chart's late render is dropped, not written into the new preview")
preview.close()

vim.fn.delete(tmp, "rf")
print("preview_spec: all passed")
