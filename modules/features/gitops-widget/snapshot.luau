local snapshot = {}
local path = "/run/gitops-status/status.json"
local maxAge = 30 * 60

function snapshot.read(api)
    local raw = api.readFile(path)
    if type(raw) == "string" and #raw <= 128 * 1024 then
        return raw
    end
end

function snapshot.decode(api, raw)
    if not raw then return end
    local ok, status = pcall(api.json.decode, raw)
    if ok and type(status) == "table" and status.version == 1
        and type(status.observedAt) == "number" and status.observedAt > 0
        and status.observedAt < math.huge then
        return status
    end
end

function snapshot.revision(value)
    return type(value) == "string" and #value == 40 and value:match("^[0-9a-f]+$") ~= nil
end

function snapshot.fresh(timestamp, now)
    return type(timestamp) == "number" and timestamp > 0 and timestamp <= now and now - timestamp <= maxAge
end

function snapshot.comparison(status, now)
    local comparison = status.comparison
    if status.remoteState ~= "fresh" or not snapshot.fresh(status.observedAt, now)
        or not snapshot.fresh(status.checkedAt, now) or type(comparison) ~= "table"
        or type(comparison.repository) ~= "string" or #comparison.repository > 165
        or not comparison.repository:match("^https://github%.com/[a-zA-Z0-9_%-]+/[a-zA-Z0-9_.%-]+%.git$")
        or not snapshot.revision(comparison.base) or comparison.base ~= status.comparisonRevision
        or not snapshot.revision(comparison.target) or comparison.target ~= status.remoteRevision then
        return
    end
    if comparison.status == "pending" or comparison.status == "unavailable" or comparison.status == "rate-limited" then
        return comparison
    end
    local incoming, outgoing = comparison.incoming, comparison.outgoing
    local function count(value)
        return type(value) == "number" and value >= 0 and value <= 2147483647 and value % 1 == 0
    end
    if comparison.status ~= "current" or type(comparison.checkedAt) ~= "number"
        or not (comparison.checkedAt > 0 and comparison.checkedAt <= now)
        or not count(incoming) or not count(outgoing) then
        return
    end
    local relationship = if incoming == 0 and outgoing == 0 then "identical"
        elseif outgoing == 0 then "ahead"
        elseif incoming == 0 then "behind"
        else "diverged"
    if comparison.relationship == relationship and (comparison.base == comparison.target) == (relationship == "identical") then
        return comparison
    end
end

return snapshot
