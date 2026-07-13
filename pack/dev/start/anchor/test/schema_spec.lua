-- Schema feature tests: pure sniff/catalog/store cores, then the client
-- paths against a fake yamlls client through the injection seams. No real
-- LSP server, no network.
-- Run: nvim --clean -l test/schema_spec.lua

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

local anchor = require("anchor")
local schema = require("anchor.schema")

-- lsp = false: house rule, specs never spawn real servers (binaries may
-- exist on this machine)
anchor.setup({ lsp = false })

-- pure: kubernetes sniff -------------------------------------------------------

check(schema.looks_kubernetes({ "apiVersion: v1", "kind: Pod" }), "sniff: manifest hit")
check(schema.looks_kubernetes({ "# c", "apiVersion: apps/v1", "metadata: {}", "kind: Deployment" }),
    "sniff: order and comments do not matter")
check(not schema.looks_kubernetes({ "apiVersion: v1" }), "sniff: apiVersion alone misses")
check(not schema.looks_kubernetes({ "kind: Deployment" }), "sniff: kind alone misses")
check(not schema.looks_kubernetes({ "  apiVersion: v1", "  kind: Pod" }),
    "sniff: nested keys miss (top-level only)")
check(not schema.looks_kubernetes({ "apiVersion:", "kind:" }), "sniff: empty values miss")
local far = {}
for i = 1, 70 do
    far[i] = "# padding"
end
far[65], far[66] = "apiVersion: v1", "kind: Pod"
check(not schema.looks_kubernetes(far), "sniff: beyond 64 lines is out of scope")

-- pure: catalog parsing ----------------------------------------------------------

local items = schema.parse_catalog(
    '{"schemas":[{"name":"A","url":"https://x/a.json"},{"name":"B","url":"https://x/b.json","fileMatch":["b.yml"]},{"name":"broken"}]}')
check(items ~= nil and #items == 2 and items[1].name == "A" and items[2].uri == "https://x/b.json",
    "catalog: entries mapped, url-less dropped")
check(schema.parse_catalog("not json") == nil, "catalog: garbage json → nil")
check(schema.parse_catalog('{"nope":true}') == nil, "catalog: missing schemas key → nil")
check(schema.parse_catalog('{"schemas":[]}') == nil, "catalog: empty list → nil")

-- pure: override map -------------------------------------------------------------

local built = schema.build_schemas(
    { [1] = { uri = "https://x/a.json" }, [2] = { uri = "kubernetes" } },
    function(buf)
        return "file:///b" .. buf
    end)
check(built["https://x/a.json"] == "file:///b1" and built.kubernetes == "file:///b2",
    "store: one key per schema uri")
built = schema.build_schemas(
    { [1] = { uri = "kubernetes" }, [2] = { uri = "kubernetes" } },
    function(buf)
        return "file:///b" .. buf
    end)
check(type(built.kubernetes) == "table" and #built.kubernetes == 2,
    "store: shared schema becomes a glob list")

-- catalog cache behavior through the seams ------------------------------------------

local tmp = vim.fn.tempname()
vim.fn.mkdir(tmp, "p")
schema._cache_dir = function()
    return tmp .. "/cache"
end

local fetched = 0
schema._fetch = function(_, cb)
    fetched = fetched + 1
    cb('{"schemas":[{"name":"Fresh","url":"https://x/fresh.json"}]}')
end

local got
schema.catalog({ catalog_ttl_days = 7 }, function(list)
    got = list
end)
vim.wait(1000, function()
    return got ~= nil
end, 10)
check(got and got[1].name == "Fresh" and fetched == 1, "catalog: fetched and delivered")
check(vim.uv.fs_stat(tmp .. "/cache/catalog.json") ~= nil, "catalog: cached to disk")

got = nil
schema.catalog({ catalog_ttl_days = 7 }, function(list)
    got = list
end)
vim.wait(1000, function()
    return got ~= nil
end, 10)
check(got and got[1].name == "Fresh" and fetched == 1, "catalog: fresh cache short-circuits the fetch")

schema._fetch = function(_, cb)
    fetched = fetched + 1
    cb(nil)
end
got = nil
schema.catalog({ catalog_ttl_days = 0 }, function(list)
    got = list
end)
vim.wait(1000, function()
    return got ~= nil
end, 10)
check(got and got[1].name == "Fresh" and fetched == 2,
    "catalog: expired ttl refetches, failed fetch falls back to stale cache")

vim.fn.delete(tmp .. "/cache", "rf")
got = nil
schema.catalog({ catalog_ttl_days = 0 }, function(list)
    got = list
end)
vim.wait(1000, function()
    return got ~= nil
end, 10)
check(got and got[1].uri == "kubernetes" and #got >= 4,
    "catalog: no cache + failed fetch → static fallback led by kubernetes")

-- client paths against a fake yamlls ---------------------------------------------------

local notified = {}
local fake = {
    name = "yamlls",
    settings = { yaml = { schemaStore = { enable = true } } },
    notify = function(_, method, params)
        notified[#notified + 1] = { method = method, params = params }
        return true
    end,
    request = function(_, method, params, handler)
        check(type(params) == "table" and type(params[1]) == "string" and params[1]:match("^file://"),
            "request params carry the buffer uri (" .. method .. ")")
        if method == "yaml/get/jsonSchema" then
            handler(nil, { { uri = "https://x/matched.json", name = "Matched" } })
        end
        return true
    end,
}
schema._client_for = function()
    return fake
end

local buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_name(buf, "/tmp/anchor-schema-test.yaml")

local cur
schema.current(buf, function(s)
    cur = s
end)
check(cur and cur.name == "Matched", "current: unwraps the first result entry")

schema.set(buf, { name = "Pinned", uri = "https://x/pinned.json" })
check(schema._store[buf] ~= nil and schema._store[buf].name == "Pinned", "set: stores the pick")
local last = notified[#notified]
check(last.method == "workspace/didChangeConfiguration", "set: announces configuration change")
check(last.params.settings.yaml.schemas["https://x/pinned.json"] == vim.uri_from_bufnr(buf),
    "set: override maps schema uri → buffer uri")
check(last.params.settings.yaml.schemaStore.enable == true, "set: shipped settings survive the merge")

-- kubernetes autodetect through the core ------------------------------------------------

local kbuf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_name(kbuf, "/tmp/anchor-k8s-test.yaml")
vim.api.nvim_buf_set_lines(kbuf, 0, -1, false, { "apiVersion: v1", "kind: Pod" })
check(schema.maybe_kubernetes(kbuf, fake) == true, "autodetect: k8s manifest applies")
check(schema._store[kbuf].uri == "kubernetes", "autodetect: kubernetes sentinel stored")
check(schema.maybe_kubernetes(kbuf, fake) == false, "autodetect: never overrides an existing pick")

local pbuf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_lines(pbuf, 0, -1, false, { "just: yaml" })
check(schema.maybe_kubernetes(pbuf, fake) == false, "autodetect: plain yaml stays quiet")

-- store hygiene on wipeout ----------------------------------------------------------------

vim.api.nvim_buf_delete(kbuf, { force = true })
schema.set(buf, { name = "Again", uri = "https://x/a.json" })
local m = notified[#notified].params.settings.yaml.schemas
check(m["https://x/a.json"] ~= nil and m.kubernetes == nil,
    "apply prunes wiped buffers from the override map")

-- command exists after wire ------------------------------------------------------------------

check(vim.api.nvim_get_commands({})["YamlSchema"] ~= nil, ":YamlSchema command registered")
check(vim.api.nvim_get_commands({})["HelmValues"] ~= nil, ":HelmValues command registered")

print("schema_spec: all passed")
