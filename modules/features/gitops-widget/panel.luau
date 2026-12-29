local snapshot = require("./snapshot.luau")
local status, comparison, raw
local stale, mainFresh, open = false, false, false
local lastRead = 0
local expanded

local function label(text, color, maxLines)
    return ui.label({
        text = text, color = color or "on_surface", maxWidth = 440, maxLines = maxLines or 1,
    })
end

local function version(value)
    return if snapshot.revision(value) then value:sub(1, 12) else "—"
end

local function date(value)
    if type(value) ~= "number" or not (value > 0 and value <= 253402300799) then
        return "—"
    end
    return noctalia.formatTime("{:%Y-%m-%d %H:%M}", value)
end

local function literal(value, maxBytes, fallback)
    if type(value) ~= "string" or value == "" or #value > maxBytes or not utf8.len(value) then
        return fallback
    end
    return value:gsub("[%z\1-\9\11-\31\127]", "")
end

local function state()
    if stale then return "GitOps status stale" end
    if status.running == true then return "Deployment in progress" end
    if status.failed == true then return "Deployment failed" end
    if status.verifying == true then return "Awaiting boot verification" end
    if status.confirming == true then return "Awaiting SSH confirmation" end
    if status.rebootRequired == true then return "Reboot required" end
    if status.remoteState == "offline" then return "Could not check main" end
    if status.remoteState == "stale" or (status.remoteState == "fresh" and not mainFresh) then
        return "Main status stale"
    end
    if status.remoteState ~= "fresh" then return "Main status unavailable" end
    if status.updateAvailable == true then return "Main differs from the compared revision" end
    if status.updateAvailable == false then return "Matches main" end
    return "Running or selected generation is not tracked"
end

local render

local function commitRows()
    local rows, seen = {}, {}
    if type(comparison.commits) ~= "table" then return rows end
    for index = 20, 1, -1 do
        local entry = comparison.commits[index]
        if type(entry) == "table" and snapshot.revision(entry.sha) and not seen[entry.sha] then
            local sha = entry.sha
            seen[sha] = true
            local subject = literal(entry.subject, 640, "(No subject)")
            local author = literal(entry.author, 320, "Unknown author")
            local body = literal(entry.body, 4096, nil)
            local details = {
                label(subject, "on_surface", 4),
                label(version(sha) .. "  ·  " .. author .. "  ·  " .. date(entry.timestamp), "on_surface_variant"),
            }
            if body and expanded == sha then
                table.insert(details, label(body, "on_surface", 1100))
                if entry.bodyTruncated == true then
                    table.insert(details, label("Description shortened.", "on_surface_variant"))
                end
            end
            local card = { key = sha, gap = 4, padding = 8, radius = 8, fill = "surface_container" }
            if body then
                card.tooltip = if expanded == sha then "Collapse description" else "Expand description"
                card.onClick = function()
                    expanded = if expanded == sha then nil else sha
                    render()
                end
            end
            table.insert(rows, ui.column(card, details))
        end
    end
    return rows
end

local function comparisonRows()
    if not mainFresh then
        local reason = if stale then "GitOps status stale"
            elseif status.remoteState == "offline" then "Could not check main"
            elseif status.remoteState == "fresh" or status.remoteState == "stale" then "Main status stale"
            else "Main status unavailable"
        return { label("No current comparison. " .. reason .. ".", "on_surface_variant", 3) }
    end
    if not comparison then
        return { label("No comparison available for these revisions.", "on_surface_variant", 2) }
    end
    if comparison.status ~= "current" then
        local message = if comparison.status == "pending" then "Waiting for a comparison from the next remote poll."
            elseif comparison.status == "rate-limited" then "The comparison API is rate-limited."
            else "Comparison unavailable. The base may be missing from the configured repository."
        return {
            label("Relationship unknown  ·  Incoming —  ·  Outgoing —"),
            label(message, "on_surface_variant", 3),
            label("Last comparison attempt: " .. date(comparison.checkedAt), "on_surface_variant"),
        }
    end

    local rows = {
        label(string.format("%s  ·  %d incoming  ·  %d outgoing",
            comparison.relationship, comparison.incoming, comparison.outgoing)),
        label(comparison.repository:match("github%.com/(.-)%.git$"), "on_surface_variant"),
        label("Current pair: " .. version(comparison.base) .. " → " .. version(comparison.target), "on_surface_variant"),
        label("Compared: " .. date(comparison.checkedAt), "on_surface_variant"),
    }
    if comparison.relationship == "diverged" then
        table.insert(rows, label("Both histories contain commits absent from the other.", "secondary", 2))
    end
    if comparison.incoming == 0 then
        table.insert(rows, label("No incoming commits.", "on_surface_variant"))
    else
        local commits = commitRows()
        if #commits == 0 then
            table.insert(rows, label("Commit preview unavailable.", "on_surface_variant"))
        elseif comparison.truncated == true or #commits < comparison.incoming then
            table.insert(rows, label("Showing the latest " .. #commits .. " incoming commits.", "on_surface_variant", 2))
        end
        for _, row in ipairs(commits) do table.insert(rows, row) end
    end
    return rows
end

render = function()
    local host = status and literal(status.host, 253, nil)
    local heading = if host then host .. " · main" else "GitOps changelog · main"
    local children = {
        ui.row({ align = "center", justify = "space_between" }, {
            ui.label({ text = heading, fontSize = 17, fontWeight = "bold", color = "primary", maxWidth = 400 }),
            ui.button({ glyph = "close", variant = "ghost", tooltip = "Close", onClick = function() panel.close() end }),
        }),
        label("Read-only changelog · deployment approval not checked", "on_surface_variant", 2),
    }
    if not status then
        table.insert(children, label("GitOps status unavailable", "on_surface_variant"))
    else
        table.insert(children, label(state(), "secondary", 2))
        local revisions = "Deployed: " .. version(status.deployedRevision)
        if snapshot.revision(status.pendingRevision) then
            revisions ..= "  ·  Pending: " .. version(status.pendingRevision)
        end
        local remote = if mainFresh then "Main: " else "Last seen main: "
        table.insert(children, label(revisions .. "  ·  " .. remote .. version(status.remoteRevision), nil, 2))
        table.insert(children, label("Last reached main: " .. date(status.lastSeenAt), "on_surface_variant"))
        table.insert(children, ui.separator({}))
        table.insert(children, ui.scroll({ key = "commits", flexGrow = 1, gap = 6 }, comparisonRows()))
    end
    panel.render(ui.column({ gap = 8, padding = 12 }, children))
end

local function refresh(force)
    local now = os.time()
    if not force and now - lastRead >= 0 and now - lastRead < 2 then return end
    lastRead = now
    local nextRaw = snapshot.read(noctalia)
    local nextStatus = if nextRaw == raw then status else snapshot.decode(noctalia, nextRaw)
    local nextStale = nextStatus ~= nil and not snapshot.fresh(nextStatus.observedAt, now)
    local nextMainFresh = nextStatus ~= nil and not nextStale and nextStatus.remoteState == "fresh"
        and snapshot.fresh(nextStatus.checkedAt, now)
    local nextComparison = nextStatus and snapshot.comparison(nextStatus, now)
    if force or nextRaw ~= raw or nextStale ~= stale or nextMainFresh ~= mainFresh
        or (nextComparison == nil) ~= (comparison == nil) then
        if not comparison or not nextComparison or comparison.base ~= nextComparison.base
            or comparison.target ~= nextComparison.target or comparison.repository ~= nextComparison.repository then
            expanded = nil
        end
        raw, status, comparison, stale, mainFresh = nextRaw, nextStatus, nextComparison, nextStale, nextMainFresh
        render()
    end
end

function onOpen()
    open = true
    panel.setWantsSecondTicks(true)
    refresh(true)
end

function onClose()
    open, raw, status, comparison, expanded = false, nil, nil, nil, nil
end

function update()
    if open then refresh(false) end
end
