local raw, visible, label, tooltip
local writes = 0
local firmwareLocked = false
barWidget = {
    setText = function(text) label = text end,
    setVisible = function(b) visible = b end,
    setTooltip = function(text) tooltip = text end,
}
noctalia = {
    readFile = function(file)
        assert(file == "/sys/devices/system/cpu/intel_pstate/no_turbo")
        return raw
    end,
    setUpdateInterval = function(ms) assert(ms > 0) end,
    runAsync = function(argv, callback)
        assert(argv[1] == "/run/wrappers/bin/sudo" and argv[2] == "-n")
        assert(argv[3]:match("^/nix/store/.+%-set%-intel%-turbo$"))
        writes += 1
        if not firmwareLocked then raw = argv[4] .. "\n" end
        callback({ exitCode = 0 })
        return true
    end,
}
update()
assert(not visible)
raw = "unknown"
update()
onClick()
assert(not visible and writes == 0)
raw = "0\n"
update()
assert(visible and label == "Turbo allowed")
onClick()
assert(raw == "1\n" and label == "Turbo disabled")
onClick()
assert(raw == "0\n" and label == "Turbo allowed")
raw = "1\n"
update()
assert(label == "Turbo disabled")
firmwareLocked = true
onClick()
onClick()
assert(writes == 3 and label == "Turbo disabled" and tooltip:match("refused"))
