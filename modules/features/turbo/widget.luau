local path = "/sys/devices/system/cpu/intel_pstate/no_turbo"
local busy = false
local refused = nil

local function state()
    local raw = noctalia.readFile(path)
    return raw and raw:match("^([01])%s*$")
end

function update()
    noctalia.setUpdateInterval(2000)
    local value = state()
    barWidget.setVisible(value ~= nil)
    if not value then return end
    if refused ~= value then refused = nil end
    barWidget.setText(value == "0" and "Turbo allowed" or "Turbo disabled")
    barWidget.setTooltip(refused and "Change refused by firmware, driver or sudo policy" or "Toggle Intel Turbo Boost")
end

function onClick()
    local value = state()
    if not value or busy or refused == value then return end
    local target = value == "0" and "1" or "0"
    busy = true
    local function finish(result)
        busy = false
        if result.exitCode ~= 0 or state() ~= target then refused = value end
        update()
    end
    if not noctalia.runAsync({ "/run/wrappers/bin/sudo", "-n", "@helper@", target }, finish) then
        finish({ exitCode = 1 })
    end
end
