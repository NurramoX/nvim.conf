-- yamlls schema intelligence: show the active JSON schema, pick another
-- per buffer, auto-apply the kubernetes schema to manifests. Request and
-- settings-override mechanics mirror yaml-companion: params are
-- { uri_from_bufnr }, overrides live in settings.yaml.schemas as
-- schema_uri → buffer_uri, announced via workspace/didChangeConfiguration.

local M = {}

local GET_SCHEMA = "yaml/get/jsonSchema"
local GET_ALL = "yaml/get/all/jsonSchemas"
local CATALOG_URL = "https://www.schemastore.org/api/json/catalog.json"

local KUBERNETES = { name = "Kubernetes (yamlls built-in)", uri = "kubernetes" }
M.KUBERNETES = KUBERNETES

-- bufnr -> { name, uri }: explicit picks and autodetects for this session
M._store = {}

-- Injection seams for tests/offline; defaults are the real thing.
M._client_for = function(buf)
    return vim.lsp.get_clients({ bufnr = buf, name = "yamlls" })[1]
end

M._fetch = function(url, cb)
    if vim.fn.executable("curl") ~= 1 then
        return cb(nil)
    end
    vim.system({ "curl", "-fsSL", "--max-time", "15", url }, { text = true }, function(out)
        cb(out.code == 0 and out.stdout or nil)
    end)
end

M._cache_dir = function()
    return vim.fn.stdpath("cache") .. "/anchor"
end

local FALLBACK = {
    KUBERNETES,
    { name = "GitHub Workflow", uri = "https://json.schemastore.org/github-workflow.json" },
    { name = "GitHub Action", uri = "https://json.schemastore.org/github-action.json" },
    { name = "docker-compose", uri = "https://json.schemastore.org/compose-spec.json" },
    { name = "Helm Chart.yaml", uri = "https://json.schemastore.org/chart.json" },
    { name = "kustomization", uri = "https://json.schemastore.org/kustomization.json" },
}

-- Pure: k8s manifests have no filename convention, so match the shape —
-- top-level apiVersion: and kind: within the first 64 lines.
function M.looks_kubernetes(lines)
    local api, kind
    for i = 1, math.min(#lines, 64) do
        local line = lines[i]
        if line:match("^apiVersion:%s*%S") then
            api = true
        end
        if line:match("^kind:%s*%S") then
            kind = true
        end
        if api and kind then
            return true
        end
    end
    return false
end

-- Pure: schemastore catalog JSON → picker items, nil when unusable.
function M.parse_catalog(json)
    local ok, decoded = pcall(vim.json.decode, json)
    if not ok or type(decoded) ~= "table" or type(decoded.schemas) ~= "table" then
        return nil
    end
    local items = {}
    for _, s in ipairs(decoded.schemas) do
        if type(s.url) == "string" and type(s.name) == "string" then
            items[#items + 1] = { name = s.name, uri = s.url }
        end
    end
    if #items == 0 then
        return nil
    end
    return items
end

-- Pure: the yaml.schemas override map. Buffers sharing a schema become a
-- glob list under that schema's key.
function M.build_schemas(store, uri_of)
    local schemas = {}
    for buf, s in pairs(store) do
        local target = uri_of(buf)
        local existing = schemas[s.uri]
        if existing == nil then
            schemas[s.uri] = target
        elseif type(existing) == "table" then
            table.insert(existing, target)
        else
            schemas[s.uri] = { existing, target }
        end
    end
    return schemas
end

-- Rebuild the override map wholesale (stale keys die with it) and tell
-- the server. Mutates client.settings in place so the config-shipped
-- settings (schemaStore etc.) survive.
local function apply(client)
    for buf in pairs(M._store) do
        if not vim.api.nvim_buf_is_loaded(buf) then
            M._store[buf] = nil
        end
    end
    local settings = client.settings or {}
    settings.yaml = settings.yaml or {}
    settings.yaml.schemas = M.build_schemas(M._store, vim.uri_from_bufnr)
    client.settings = settings
    client:notify("workspace/didChangeConfiguration", { settings = client.settings })
end

function M.set(buf, schema)
    local client = M._client_for(buf)
    if not client then
        vim.notify("anchor: yamlls not attached to this buffer", vim.log.levels.WARN)
        return
    end
    M._store[buf] = schema
    apply(client)
end

function M.current(buf, cb)
    local client = M._client_for(buf)
    if not client then
        return cb(nil)
    end
    client:request(GET_SCHEMA, { vim.uri_from_bufnr(buf) }, function(err, result)
        if err or type(result) ~= "table" then
            return cb(nil)
        end
        cb(result[1])
    end, buf)
end

-- Catalog with a TTL'd disk cache; a stale cache beats the static
-- fallback, the fallback beats nothing.
function M.catalog(config, cb)
    local dir = M._cache_dir()
    local path = dir .. "/catalog.json"

    local function from_disk()
        local f = io.open(path, "r")
        if not f then
            return nil
        end
        local items = M.parse_catalog(f:read("*a"))
        f:close()
        return items
    end

    local st = vim.uv.fs_stat(path)
    local ttl = (config.catalog_ttl_days or 7) * 86400
    if st and os.time() - st.mtime.sec < ttl then
        local items = from_disk()
        if items then
            return cb(items)
        end
    end

    M._fetch(CATALOG_URL, vim.schedule_wrap(function(body)
        local items = body and M.parse_catalog(body) or nil
        if items then
            vim.fn.mkdir(dir, "p")
            local f = io.open(path, "w")
            if f then
                f:write(body)
                f:close()
            end
            return cb(items)
        end
        cb(from_disk() or vim.deepcopy(FALLBACK))
    end))
end

function M.show(buf)
    if not M._client_for(buf) then
        vim.notify("anchor: yamlls not attached to this buffer", vim.log.levels.WARN)
        return
    end
    M.current(buf, function(schema)
        if schema and schema.uri then
            local label = schema.name and (schema.name .. " — " .. schema.uri) or schema.uri
            vim.notify("anchor: schema: " .. label)
        else
            vim.notify("anchor: no schema matched — :YamlSchema pick to choose one")
        end
    end)
end

function M.pick(buf)
    local client = M._client_for(buf)
    if not client then
        vim.notify("anchor: yamlls not attached to this buffer", vim.log.levels.WARN)
        return
    end
    local config = require("anchor").config.schema

    local function choose(items)
        if not (items[1] and items[1].uri == KUBERNETES.uri) then
            table.insert(items, 1, KUBERNETES)
        end
        vim.ui.select(items, {
            prompt = "yamlls schema",
            format_item = function(it)
                return it.name or it.uri
            end,
        }, function(choice)
            if choice then
                M.set(buf, { name = choice.name, uri = choice.uri })
            end
        end)
    end

    client:request(GET_ALL, { vim.uri_from_bufnr(buf) }, function(err, result)
        if not err and type(result) == "table" and #result > 0 then
            local items = {}
            for _, s in ipairs(result) do
                if s.uri then
                    items[#items + 1] = { name = s.name or s.uri, uri = s.uri }
                end
            end
            choose(items)
        else
            M.catalog(config, choose)
        end
    end, buf)
end

-- Autodetect core, callable with an injected client in tests.
function M.maybe_kubernetes(buf, client)
    if M._store[buf] then
        return false
    end
    local lines = vim.api.nvim_buf_get_lines(buf, 0, 64, false)
    if not M.looks_kubernetes(lines) then
        return false
    end
    M._store[buf] = KUBERNETES
    apply(client)
    return true
end

function M.wire(group)
    vim.api.nvim_create_user_command("YamlSchema", function(cmd)
        local buf = vim.api.nvim_get_current_buf()
        if cmd.args == "pick" then
            M.pick(buf)
        else
            M.show(buf)
        end
    end, {
        nargs = "?",
        complete = function()
            return { "pick" }
        end,
        desc = "Show or pick the yamlls JSON schema for this buffer",
    })

    vim.api.nvim_create_autocmd("LspAttach", {
        group = group,
        callback = function(args)
            if not require("anchor").config.schema.kubernetes_autodetect then
                return
            end
            local client = vim.lsp.get_client_by_id(args.data.client_id)
            if client and client.name == "yamlls" then
                M.maybe_kubernetes(args.buf, client)
            end
        end,
    })

    vim.api.nvim_create_autocmd("BufWipeout", {
        group = group,
        callback = function(args)
            M._store[args.buf] = nil
        end,
    })
end

return M
