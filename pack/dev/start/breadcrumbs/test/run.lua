-- Runs every *_spec.lua in this directory in its own headless nvim process.
-- Usage: nvim --clean -l test/run.lua   (nonzero exit on any failure)

local here = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
local specs = vim.fn.glob(here .. "/*_spec.lua", false, true)
table.sort(specs)

local failed = 0
for _, spec in ipairs(specs) do
    local res = vim.system({ vim.v.progpath, "--clean", "-l", spec }):wait()
    local name = vim.fs.basename(spec)
    if res.code == 0 then
        io.write(("PASS %s\n"):format(name))
    else
        failed = failed + 1
        io.write(("FAIL %s (exit %d)\n%s%s\n"):format(
            name, res.code, res.stdout or "", res.stderr or ""))
    end
end

if failed > 0 then
    io.write(("%d of %d specs failed\n"):format(failed, #specs))
    os.exit(1)
end
io.write(("all %d specs passed\n"):format(#specs))
