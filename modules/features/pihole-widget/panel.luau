local view = require("./view.luau")
local open = false
local lastFresh, lastHistoryFresh

local function label(text, color, lines)
    return ui.label({ text = text, color = color or "on_surface", maxWidth = 415, maxLines = lines or 1 })
end

local function historyRows(status, current)
    local history = status.history
    if not history then
        return { label(if status.historyStatus == "unavailable" then "Activity history unavailable."
            else "Waiting for activity history.", "on_surface_variant") }
    end
    local points = history.points
    local detail = if current then "Aggregate activity (up to 24 hours)" else "Aggregate activity (last known)"
    local rows = { label(detail, "secondary") }
    if #points == 0 then
        table.insert(rows, label("No activity samples in the server's history window.", "on_surface_variant", 2))
        return rows
    end
    local allowed, blocked, maximum = {}, {}, 1
    for _, point in ipairs(points) do maximum = math.max(maximum, point.allowed, point.blocked) end
    for _, point in ipairs(points) do
        table.insert(allowed, point.allowed / maximum)
        table.insert(blocked, point.blocked / maximum)
    end
    table.insert(rows, ui.graph({ values = allowed, values2 = blocked, height = 68, color = "primary", color2 = "error" }))
    table.insert(rows, ui.row({ gap = 16 }, { label("Not blocked", "primary"), label("Blocked", "error") }))
    table.insert(rows, label(view.time(points[1].timestamp) .. " → " .. view.time(points[#points].timestamp), "on_surface_variant", 2))
    return rows
end

local function dnsRows(dns)
    local rows = {
        ui.separator({}),
        label("Local DNS · " .. view.dnsLabel(dns), "secondary", 2),
    }
    if dns.source then table.insert(rows, label("Source: " .. dns.source, "on_surface_variant")) end
    if view.dnsReason(dns) then table.insert(rows, label(view.dnsReason(dns), "on_surface_variant", 3)) end
    for index, scope in ipairs(dns.evidence or {}) do
        if index > 8 then
            table.insert(rows, label("Additional DNS scopes omitted.", "on_surface_variant"))
            break
        end
        local routing = if scope.default then "Default DNS" else "Domain routing"
        table.insert(rows, label(scope.interface .. " · " .. routing .. ": " .. table.concat(scope.addresses, ", "), nil, 3))
        if #scope.domains > 0 then
            table.insert(rows, label("Domains: " .. table.concat(scope.domains, ", "), "on_surface_variant", 3))
        end
    end
    table.insert(rows, label("Configured system DNS only; apps and browsers may use a different resolver.", "on_surface_variant", 3))
    return rows
end

local function render()
    if not open then return end
    local status = view.snapshot()
    lastFresh = view.summaryFresh(status)
    lastHistoryFresh = status.historyStatus == "current" and lastFresh and view.fresh(status.history, 630)
    local summary = status.summary
    local rows = {
        label(view.apiStatus(status), "secondary", 2),
        label(view.blockingLabel(status), "on_surface", 2),
        label("Last successful statistics: " .. view.time(summary and summary.at), "on_surface_variant"),
    }
    if summary then
        if not lastFresh then table.insert(rows, label("Last known statistics (stale)", "tertiary")) end
        table.insert(rows, label("Total queries: " .. view.number(summary.total)
            .. "  ·  Blocked: " .. view.number(summary.blocked) .. " (" .. view.percent(summary.percent) .. ")", nil, 2))
        table.insert(rows, label("Active clients (24 h): " .. view.number(summary.clients)
            .. "  ·  Blocklist domains: " .. view.number(summary.domains), nil, 2))
        if summary.forwarded ~= nil or summary.cached ~= nil then
            table.insert(rows, label("Forwarded: " .. view.number(summary.forwarded)
                .. "  ·  Cached/local: " .. view.number(summary.cached), "on_surface_variant", 2))
        end
    else
        table.insert(rows, label("No statistics yet.", "on_surface_variant"))
    end
    for _, row in ipairs(historyRows(status, lastHistoryFresh)) do table.insert(rows, row) end
    for _, row in ipairs(dnsRows(status.dns or {})) do table.insert(rows, row) end

    panel.render(ui.column({ gap = 10, padding = 12 }, {
        ui.row({ align = "center", justify = "space_between" }, {
            ui.label({ text = "Pi-hole monitor", color = "primary", fontSize = 17, fontWeight = "bold" }),
            ui.button({ glyph = "close", tooltip = "Close", variant = "ghost", onClick = function() panel.close() end }),
        }),
        ui.scroll({ key = "details", flexGrow = 1, gap = 8 }, rows),
    }))
end

function onOpen()
    open = true
    panel.setWantsSecondTicks(true)
    render()
end

function onClose()
    open = false
end

function update()
    if not open then return end
    local status = view.snapshot()
    local fresh = view.summaryFresh(status)
    local historyFresh = status.historyStatus == "current" and fresh and view.fresh(status.history, 630)
    if lastFresh ~= fresh or lastHistoryFresh ~= historyFresh then render() end
end

noctalia.state.watch("snapshot", render)
