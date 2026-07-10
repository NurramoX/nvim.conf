-- Pure-logic tests: width computation, fade math, big-jump predicate,
-- setup/config merging, highlight defaults, and the entry-file contract.
-- Run: nvim --clean -l test/pure_spec.lua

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

local beacon = require("beacon")

-- load smoke
beacon.setup({})
check(type(beacon.flash) == "function", "module loads and setup({}) succeeds headless")
check(beacon.is_configured(), "setup marks the module configured")

-- config merging
beacon.setup({ min_jump = 5 })
check(
    beacon.config.min_jump == 5
        and beacon.config.frequency == 7
        and beacon.config.interval == 60,
    "setup merges user opts over defaults"
)
beacon.setup({})
check(beacon.config.min_jump == 10, "setup with no opts restores pristine defaults")

-- width computation
check(beacon.compute_width("", 80) == 1, "empty line flashes with width 1")
check(beacon.compute_width("abc", 80) == 3, "plain ascii width is character count")
local mb = "ééé漢字"
check(#mb == 12, "fixture sanity: multibyte sample is 12 bytes")
check(vim.fn.strdisplaywidth(mb) == 7, "fixture sanity: multibyte sample is 7 cells")
check(beacon.compute_width(mb, 80) == 7, "multibyte width uses display cells (7), not bytes (12)")
check(beacon.compute_width(string.rep("x", 200), 80) == 80, "width clamps to the window width")
check(beacon.compute_width("abc") == 3, "clamp is optional")

-- fade math
check(beacon.ticks_to_close(7, 0) == 15, "ticks_to_close(7, 0) == 15 (~840ms at 60ms ticks)")
check(beacon.ticks_to_close(100, 0) == 1, "ticks_to_close(100, 0) == 1")
check(beacon.ticks_to_close(7, 90) == 2, "ticks_to_close(7, 90) == 2")

-- big-jump predicate
check(beacon.is_big_jump(nil, 1, 100, 10) == false, "nil cache: first event in a window only seeds")
check(beacon.is_big_jump({ line = 1, buf = 1 }, 1, 12, 10) == true, "delta 11 > min_jump 10 flashes")
check(beacon.is_big_jump({ line = 1, buf = 1 }, 1, 11, 10) == false, "delta == min_jump does not flash")
check(beacon.is_big_jump({ line = 1, buf = 1 }, 1, 2, 10) == false, "delta 1 does not flash")
check(beacon.is_big_jump({ line = 100, buf = 1 }, 1, 50, 10) == true, "upward jumps count (absolute delta)")
check(beacon.is_big_jump({ line = 1, buf = 1 }, 2, 200, 10) == false, "buffer change resets without flashing")

-- highlight contract
local hl = vim.api.nvim_get_hl(0, { name = "BeaconFlash" })
check(hl.bg == 0xc43963, "BeaconFlash defaults to bg #c43963 (the flash IS the background)")
vim.api.nvim_set_hl(0, "BeaconFlash", { bg = "#112233" })
beacon.setup({})
local hl2 = vim.api.nvim_get_hl(0, { name = "BeaconFlash" })
check(hl2.bg == 0x112233, "a user BeaconFlash override survives setup (default = true)")

-- config validation: degenerate fade values must be rejected up front —
-- frequency <= 0 makes the fade non-terminating and interval 0 turns the
-- uv timer into a one-shot; both leak the float and the timer
check(not pcall(beacon.setup, { frequency = 0 }), "setup rejects frequency = 0")
check(not pcall(beacon.setup, { frequency = -7 }), "setup rejects negative frequency")
check(not pcall(beacon.setup, { frequency = 7.5 }), "setup rejects fractional frequency")
check(not pcall(beacon.setup, { interval = 0 }), "setup rejects interval = 0")
check(not pcall(beacon.setup, { interval = -60 }), "setup rejects negative interval")
check(not pcall(beacon.setup, { interval = "60" }), "setup rejects a non-number interval")
check(not pcall(beacon.setup, { min_jump = -1 }), "setup rejects negative min_jump")
check(not pcall(beacon.setup, 5), "setup rejects a non-table argument")
check(
    beacon.config.min_jump == 10
        and beacon.config.frequency == 7
        and beacon.config.interval == 60,
    "a rejected setup leaves the previous config untouched"
)

-- entry-file contract, in a separate headless instance. A failing `+lua`
-- startup command does NOT make nvim exit nonzero, so out.code alone proves
-- nothing: the child must emit a success marker on stdout via io.write,
-- which an error (or an unsourced entry) can never produce.
local out = vim.system({
    "nvim", "--clean", "--headless",
    "--cmd", "set runtimepath^=" .. root,
    "+lua io.write(('loaded=%s configured=%s'):format(tostring(vim.g.loaded_beacon), tostring(require('beacon').is_configured())))",
    "+quit",
}):wait()
check(out.code == 0 and (out.stdout or ""):find("loaded=true configured=true", 1, true) ~= nil,
    "entry file sources and configures under nvim --clean --headless"
    .. (" (stdout: %q, stderr: %q)"):format(out.stdout or "", out.stderr or ""))

local out2 = vim.system({
    "nvim", "--clean", "--headless",
    "--cmd", "set runtimepath^=" .. root,
    "--cmd", "lua require('beacon').setup({ min_jump = 3 })",
    "+lua io.write('min_jump=' .. tostring(require('beacon').config.min_jump))",
    "+quit",
}):wait()
check(out2.code == 0 and (out2.stdout or ""):find("min_jump=3", 1, true) ~= nil,
    "entry does not clobber an earlier user setup() call"
    .. (" (stdout: %q, stderr: %q)"):format(out2.stdout or "", out2.stderr or ""))

print("pure_spec: all ok")
