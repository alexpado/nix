local view = require("./view.luau")

local function prefixText(prefix, text)
    return if text and text ~= "" then prefix .. " · " .. text else prefix
end

function update()
    local status = view.snapshot()
    local dns = status.dns or {}
    local visible = not (noctalia.getConfig("hide_unreachable") == true and view.isUnreachable(status.api))
    barWidget.setVisible(visible)
    if not visible then
        barWidget.setText("")
        barWidget.setTooltip("")
        return
    end

    local fresh = view.summaryFresh(status)
    local text = ""
    local glyph, color
    if fresh then
        local summary = status.summary
        local metric = noctalia.getConfig("metric")

        if metric ~= "none" then
            text = if metric == "percent" or not metric
                then view.percent(summary.percent)
                else view.number(summary[metric])
        end

        if status.blockingStatus == "current" and status.blocking and status.blocking.value == "disabled"
            and view.fresh(status.blocking, (status.interval or 30) * 2 + 10) then
            text, glyph, color = prefixText("Off", text), "shield-off", "error"
        elseif status.blockingStatus == "current" and status.blocking and status.blocking.value == "failed"
            and view.fresh(status.blocking, (status.interval or 30) * 2 + 10) then
            text, glyph, color = prefixText("Failed", text), "toast-error", "error"
        elseif status.blocking then
            glyph, color = "shield-check", "tertiary"
        else
            glyph, color = "shield-off", "error"
        end
    else
        text = if status.summary then "Stale" else ""
        if view.isUnreachable(status.api) then
            glyph, color = "weather-cloud-off", if status.api == "tls-failure" then "error" else "on_surface_variant"
        elseif status.api == "authentication" or (type(status.api) == "string" and status.api:match("^keyring%-")) then
            glyph, color = "lock", "error"
        elseif status.api == "connecting" then
            glyph, color = "clock", "secondary"
        else
            glyph, color = "info", "on_surface_variant"
        end
    end
    local lines = {
        view.apiStatus(status), view.blockingLabel(status), "Local DNS: " .. view.dnsLabel(dns),
    }
    if status.summary then
        table.insert(lines, "Last successful statistics: " .. view.time(status.summary.at))
        if not fresh then table.insert(lines, "Cached statistics are stale") end
    end
    barWidget.setGlyph(glyph)
    barWidget.setGlyphColor(color, "script")
    barWidget.setText(text)
    barWidget.setTooltip(table.concat(lines, "\n"))
end

function onClick()
    noctalia.togglePanel("alexpado/pihole:details")
end

noctalia.setUpdateInterval(2000)
