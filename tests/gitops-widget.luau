local now = os.time()
local payload
local visible, glyph, color, tooltip, interval
noctalia = {
    readFile = function(path)
        assert(path == "/run/gitops-status/status.json")
        return payload and "fixture"
    end,
    json = { decode = function() return payload end },
    setUpdateInterval = function(value) interval = value end,
    formatTime = function(_, value) return tostring(value) end,
}
barWidget = {
    setVisible = function(value) visible = value end,
    setGlyph = function(value) glyph = value end,
    setGlyphColor = function(value) color = value end,
    setTooltip = function(value) tooltip = value end,
}

local function displayStatus(fields)
    payload = { version = 1, observedAt = now, remoteState = "fresh", updateAvailable = false, running = false }
    for key, value in pairs(fields) do payload[key] = value end
    update()
end

update()
assert(visible and tooltip == "GitOps status unavailable" and interval == 2000)
payload = "malformed"
update()
assert(visible and tooltip == "GitOps status unavailable")
displayStatus({})
assert(not visible)
displayStatus({ updateAvailable = true, remoteRevision = string.rep("a", 40), checkedAt = now })
assert(visible and glyph == "download" and color == "primary")
assert(tooltip:find("Main: aaaaaaaaaaaa", 1, true) and tooltip:find("Last check: " .. now, 1, true))
displayStatus({ running = true, updateAvailable = true })
assert(glyph == "busy")
displayStatus({ rebootRequired = true, updateAvailable = true })
assert(glyph == "reboot" and tooltip:find("Reboot required", 1, true))
assert(tooltip:find("Main update available", 1, true))
displayStatus({ verifying = true })
assert(glyph == "shield-check" and tooltip:find("Awaiting boot verification", 1, true))
displayStatus({ confirming = true })
assert(glyph == "shield-check" and tooltip:find("Awaiting SSH confirmation", 1, true))
displayStatus({ failed = true })
assert(glyph == "toast-error" and color == "error")
displayStatus({ remoteState = "offline", updateAvailable = true, remoteRevision = string.rep("b", 40) })
assert(glyph == "weather-cloud-off" and tooltip:find("Last seen main: bbbbbbbbbbbb", 1, true))
assert(not tooltip:find("Main update available", 1, true))
displayStatus({ remoteState = "stale" })
assert(glyph == "clock" and tooltip:find("Main status stale", 1, true))
displayStatus({ observedAt = now - 1801, running = true })
assert(glyph == "clock" and tooltip:find("GitOps status stale", 1, true))
payload = { version = 1, observedAt = now, remoteState = "fresh" }
update()
assert(visible and tooltip:find("not tracked", 1, true))
assert(onClick == nil)
