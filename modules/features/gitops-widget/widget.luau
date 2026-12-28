local snapshot = require("./snapshot.luau")

local function display(glyph, color, lines, countText)
    barWidget.setVisible(true)
    barWidget.setGlyph(glyph)
    barWidget.setGlyphColor(color, "script")
    barWidget.setText(countText or "")
    barWidget.setTooltip(table.concat(lines, "\n"))
end

local function addRevision(lines, label, revision)
    if snapshot.revision(revision) then
        table.insert(lines, label .. ": " .. revision:sub(1, 12))
    end
end

local function addTime(lines, label, timestamp)
    if type(timestamp) == "number" and timestamp > 0 and timestamp <= os.time() then
        table.insert(lines, label .. ": " .. noctalia.formatTime("{:%Y-%m-%d %H:%M}", timestamp))
    end
end

function update()
    noctalia.setUpdateInterval(2000)
    local status = snapshot.decode(noctalia, snapshot.read(noctalia))
    if not status then
        display("weather-cloud-off", "on_surface_variant", { "GitOps status unavailable" })
        return
    end

    local now = os.time()
    if not snapshot.fresh(status.observedAt, now) then
        local lines = { "GitOps status stale" }
        addTime(lines, "Last status", status.observedAt)
        display("clock", "on_surface_variant", lines)
        return
    end

    local lines = {}
    local glyph, color
    local function add(label, icon, role)
        table.insert(lines, label)
        if not glyph then
            glyph, color = icon, role
        end
    end

    if status.running == true then add("GitOps deployment in progress", "busy", "primary") end
    if status.failed == true then add("GitOps deployment failed", "toast-error", "error") end
    if status.verifying == true then add("Awaiting boot verification", "shield-check", "secondary") end
    if status.confirming == true then add("Awaiting SSH confirmation", "shield-check", "secondary") end
    if status.rebootRequired == true then add("Reboot required", "reboot", "tertiary") end

    if status.remoteState == "fresh" then
        if status.updateAvailable == true then
            add("Main update available (approval not checked)", "download", "primary")
        elseif status.updateAvailable ~= false and status.confirming ~= true then
            add("Running or selected generation is not tracked by GitOps", "info", "on_surface_variant")
        end
    elseif status.remoteState == "offline" then
        add("Could not check main", "weather-cloud-off", "on_surface_variant")
    elseif status.remoteState == "stale" then
        add("Main status stale", "clock", "on_surface_variant")
    else
        add("Main status unavailable", "weather-cloud-off", "on_surface_variant")
    end
    if type(status.running) ~= "boolean" then
        add("GitOps activity unavailable", "info", "on_surface_variant")
    end

    if not glyph then
        barWidget.setText("")
        barWidget.setTooltip("")
        barWidget.setVisible(false)
        return
    end

    addRevision(lines, "Deployed", status.deployedRevision)
    addRevision(lines, "Pending", status.pendingRevision)
    addRevision(lines, status.remoteState == "fresh" and "Main" or "Last seen main", status.remoteRevision)
    addRevision(lines, "Last GitOps result", status.resultRevision)
    addTime(lines, "Last check", status.checkedAt)
    if status.remoteState ~= "fresh" then addTime(lines, "Last reached main", status.lastSeenAt) end
    addTime(lines, "Last GitOps result", status.resultAt)
    local countText
    if status.remoteState == "fresh" and status.updateAvailable == true then
        local comparison = snapshot.comparison(status, now)
        if comparison and comparison.relationship == "ahead" and comparison.status == "current" then
            countText = tostring(comparison.incoming)
            table.insert(lines, "Incoming commits: " .. comparison.incoming)
        elseif comparison and comparison.relationship == "diverged" then
            table.insert(lines, "Main and the compared revision have diverged")
        elseif comparison and comparison.relationship == "behind" then
            table.insert(lines, "Main is behind the compared revision")
        else
            table.insert(lines, "Incoming commit count unavailable")
        end
    end
    display(glyph, color, lines, countText)
end

function onClick()
    noctalia.togglePanel("alexpado/gitops:changelog")
end
