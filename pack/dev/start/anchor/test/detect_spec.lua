-- Pure detection tests: classify / template_chart_root / chart_root against
-- a stubbed filesystem — no disk, no buffers.
-- Run: nvim --clean -l test/detect_spec.lua

local src = debug.getinfo(1, "S").source:sub(2)
local root = vim.fs.dirname(vim.fs.dirname(assert(vim.uv.fs_realpath(src))))
vim.opt.runtimepath:prepend(root)

local function check(cond, msg)
    if not cond then
        io.stderr:write("FAIL - " .. msg .. "\n")
        os.exit(1)
    end
    print("ok - " .. msg)
end

local detect = require("anchor.detect")

local fs = {
    ["/repo/chart/Chart.yaml"] = true,
    ["/repo/chart/charts/sub/Chart.yaml"] = true,
    ["/repo/deco/Chart.yaml"] = true,
}
local function readable(p)
    return fs[p] == true
end

-- helm classification ------------------------------------------------------

check(detect.classify("/repo/chart/templates/deployment.yaml", readable) == "helm",
    "template yaml in a chart → helm")
check(detect.classify("/repo/chart/templates/nested/dir/svc.yml", readable) == "helm",
    "nested template yml → helm")
check(detect.classify("/repo/chart/templates/_helpers.tpl", readable) == "helm",
    "_helpers.tpl → helm")
check(detect.classify("/repo/chart/templates/NOTES.txt", readable) == "helm",
    "NOTES.txt → helm")
check(detect.classify("/repo/nochart/templates/deploy.yaml", readable) == nil,
    "templates dir without Chart.yaml ancestor → nil")
check(detect.classify("/repo/chart/templates/hook.sh", readable) == nil,
    "non-template extension in templates → nil")
check(detect.classify("/repo/chart/crds/crd.yaml", readable) == nil,
    "chart file outside templates → nil")
check(detect.classify("/templates/deploy.yaml", readable) == nil,
    "templates at filesystem root → nil (empty chart root)")

-- nested charts and decoy templates dirs ------------------------------------

check(detect.template_chart_root("/repo/chart/charts/sub/templates/x.yaml", readable)
    == "/repo/chart/charts/sub", "subchart resolves to the innermost chart root")
check(detect.template_chart_root("/repo/deco/templates/inner/templates/x.yaml", readable)
    == "/repo/deco", "outer split wins when the inner one has no Chart.yaml")
fs["/repo/deco/templates/inner/Chart.yaml"] = true
check(detect.template_chart_root("/repo/deco/templates/inner/templates/x.yaml", readable)
    == "/repo/deco/templates/inner", "inner split wins once it has a Chart.yaml (rightmost-first)")
fs["/repo/deco/templates/inner/Chart.yaml"] = nil
check(detect.template_chart_root("/repo/nochart/templates/x.yaml", readable) == nil,
    "no Chart.yaml at any split → nil")

-- values classification ------------------------------------------------------

check(detect.classify("/repo/chart/values.yaml", readable) == "yaml.helm-values",
    "values.yaml next to Chart.yaml → yaml.helm-values")
check(detect.classify("/repo/chart/values-prod.yml", readable) == "yaml.helm-values",
    "values-prod.yml → yaml.helm-values")
check(detect.classify("/repo/chart/values.lint.yaml", readable) == "yaml.helm-values",
    "values.lint.yaml → yaml.helm-values")
check(detect.classify("/repo/other/values.yaml", readable) == nil,
    "values.yaml without sibling Chart.yaml → nil")
check(detect.classify("/repo/chart/myvalues.yaml", readable) == nil,
    "prefix before 'values' does not match")

-- chart_root walk-up ---------------------------------------------------------

check(detect.chart_root("/repo/chart/values.yaml", readable) == "/repo/chart",
    "chart_root: sibling Chart.yaml")
check(detect.chart_root("/repo/chart/Chart.yaml", readable) == "/repo/chart",
    "chart_root: Chart.yaml itself")
check(detect.chart_root("/repo/chart/templates/deployment.yaml", readable) == "/repo/chart",
    "chart_root: template file resolves through the split")
check(detect.chart_root("/repo/chart/ci/pipeline.yaml", readable) == "/repo/chart",
    "chart_root: ascends from a nested non-template dir")
check(detect.chart_root("/somewhere/else/random.yaml", readable) == nil,
    "chart_root: nil outside any chart")

print("detect_spec: all passed")
