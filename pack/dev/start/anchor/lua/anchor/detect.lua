-- Filetype decisions and chart-root discovery. The decision core is pure:
-- `readable` is injected so tests run against a stubbed filesystem.

local M = {}

local function default_readable(path)
    return vim.uv.fs_stat(path) ~= nil
end

local TEMPLATE_EXT = { yaml = true, yml = true, tpl = true, txt = true }

-- Chart root for a path under a templates dir. Rightmost `/templates/`
-- split first: a templates dir nested inside another chart resolves to the
-- innermost chart that actually has a Chart.yaml.
function M.template_chart_root(path, readable)
    readable = readable or default_readable
    local starts = {}
    local from = 1
    while true do
        local s = path:find("/templates/", from, true)
        if not s then
            break
        end
        starts[#starts + 1] = s
        from = s + 1
    end
    for i = #starts, 1, -1 do
        local root = path:sub(1, starts[i] - 1)
        if root ~= "" and readable(root .. "/Chart.yaml") then
            return root
        end
    end
    return nil
end

-- The filetype decision: "helm", "yaml.helm-values", or nil (fall through
-- to stock detection). Lowercase extensions only — the filetype.add
-- pattern layer is lowercase, matching stock nvim's case-sensitivity.
function M.classify(path, readable)
    readable = readable or default_readable
    local base = path:match("[^/]*$")
    if path:find("/templates/", 1, true) then
        local ext = base:match("%.([^.]+)$")
        if ext and TEMPLATE_EXT[ext] and M.template_chart_root(path, readable) then
            return "helm"
        end
    end
    if base:match("^values.*%.ya?ml$") then
        local dir = path:match("^(.*)/[^/]*$")
        if dir and dir ~= "" and readable(dir .. "/Chart.yaml") then
            return "yaml.helm-values"
        end
    end
    return nil
end

-- Chart root for an arbitrary chart file: the templates split when the
-- path has one, else the nearest ancestor dir holding a Chart.yaml.
-- Bounded at $HOME and at 40 levels so a stray file never walks the world.
function M.chart_root(path, readable)
    readable = readable or default_readable
    local root = M.template_chart_root(path, readable)
    if root then
        return root
    end
    local home = vim.env.HOME
    local dir = path:match("^(.*)/[^/]*$")
    for _ = 1, 40 do
        if not dir or dir == "" or dir == "/" then
            return nil
        end
        if readable(dir .. "/Chart.yaml") then
            return dir
        end
        if dir == home then
            return nil
        end
        dir = dir:match("^(.*)/[^/]*$")
    end
    return nil
end

function M.wire()
    vim.treesitter.language.register("yaml", "yaml.helm-values")

    local function by_path(path)
        return M.classify(vim.fs.normalize(path))
    end

    vim.filetype.add({
        pattern = {
            [".*/templates/.*%.ya?ml"] = by_path,
            [".*/templates/.*%.tpl"] = by_path,
            [".*/templates/.*%.txt"] = by_path,
            [".*/values.*%.ya?ml"] = by_path,
        },
    })
end

return M
