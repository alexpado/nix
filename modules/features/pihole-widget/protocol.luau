local protocol = {}

local function ipv6(host)
    if not host:match("^[%x:]+$") or not host:find(":", 1, true) or host:find(":::", 1, true) then return false end
    local compressed = host:find("::", 1, true)
    if compressed and host:find("::", compressed + 2, true) then return false end
    if not compressed and (host:sub(1, 1) == ":" or host:sub(-1) == ":") then return false end
    local groups = 0
    for group in host:gmatch("[^:]+") do
        if #group > 4 then return false end
        groups += 1
    end
    return if compressed then groups < 8 else groups == 8
end

local function hostname(host)
    if #host > 253 or not host:match("^[%w.-]+$") or host:find("..", 1, true)
        or host:sub(1, 1) == "." or host:sub(-1) == "." then
        return false
    end
    local numeric = host:match("^[%d.]+$") ~= nil
    local labels = 0
    for label in host:gmatch("[^.]+") do
        if #label > 63 or not label:match("^%w") or not label:match("%w$") then return false end
        if numeric and (#label > 3 or (#label > 1 and label:sub(1, 1) == "0") or tonumber(label) > 255) then
            return false
        end
        labels += 1
    end
    -- Avoid curl's alternate encodings for numeric IPv4 addresses.
    local last = host:match("([^.]+)$")
    return if numeric then labels == 4
        else labels > 0 and not last:match("^%d+$") and not last:match("^0[xX]%x+$")
end

function protocol.origin(value)
    if type(value) ~= "string" or #value > 300 then return nil end
    local authority = value:match("^https://([^/]+)/?$")
    if not authority then return nil end
    local host, port
    if authority:sub(1, 1) == "[" then
        host, port = authority:match("^(%[[%x:]+%]):(%d+)$")
        host = host or authority:match("^(%[[%x:]+%])$")
        if not host or not ipv6(host:sub(2, -2)) then return nil end
    else
        host, port = authority:match("^([%w.-]+):(%d+)$")
        host = host or authority:match("^([%w.-]+)$")
        if not host or not hostname(host) then return nil end
    end
    if port then
        if #port > 5 or tonumber(port) < 1 or tonumber(port) > 65535 then return nil end
        port = tonumber(port)
    end
    return "https://" .. host:lower() .. (if port and port ~= 443 then ":" .. port else "")
end

function protocol.decode(api, response, limit)
    if type(response) ~= "string" or #response == 0 or #response > limit then return nil end
    local ok, value = pcall(api.json.decode, response)
    if ok and type(value) == "table" then return value end
end

local function count(value)
    return type(value) == "number" and value >= 0 and value <= 9007199254740991 and value % 1 == 0
end

function protocol.session(value)
    local session = value and value.session
    if type(session) == "table" and session.valid == true and type(session.sid) == "string"
        and #session.sid >= 16 and #session.sid <= 128 and session.sid:match("^[A-Za-z0-9+/_-]+=?=?$")
        and count(session.validity) and session.validity > 0 then
        return session.sid, math.min(session.validity, 86400)
    end
end

function protocol.summary(value)
    if not value or type(value.queries) ~= "table" then return nil end
    local queries = value.queries
    if not count(queries.total) or not count(queries.blocked) or queries.blocked > queries.total
        or type(queries.percent_blocked) ~= "number"
        or not (queries.percent_blocked >= 0 and queries.percent_blocked <= 100) then return nil end
    local expected = if queries.total == 0 then 0 else queries.blocked * 100 / queries.total
    if math.abs(expected - queries.percent_blocked) > 0.05 then return nil end
    local clients = type(value.clients) == "table" and value.clients.active
    local domains = type(value.gravity) == "table" and value.gravity.domains_being_blocked
    return {
        total = queries.total, blocked = queries.blocked, percent = queries.percent_blocked,
        clients = if count(clients) then clients else nil,
        domains = if count(domains) then domains else nil,
        forwarded = if count(queries.forwarded) then queries.forwarded else nil,
        cached = if count(queries.cached) then queries.cached else nil,
    }
end

function protocol.blocking(value)
    local state = value and value.blocking
    if state == "enabled" or state == "disabled" or state == "unknown" or state == "failed" then
        return state
    end
end

function protocol.history(value)
    if not value or type(value.history) ~= "table" or #value.history > 512 then return nil end
    local points, previous = {}, 0
    for key in pairs(value.history) do
        if not count(key) or key < 1 or key > #value.history then return nil end
    end
    for _, point in ipairs(value.history) do
        if type(point) ~= "table" or type(point.timestamp) ~= "number"
            or not (point.timestamp > previous and point.timestamp < 4102444800)
            or not count(point.total) or not count(point.blocked) or point.blocked > point.total then return nil end
        table.insert(points, { timestamp = point.timestamp, allowed = point.total - point.blocked, blocked = point.blocked })
        previous = point.timestamp
    end
    return points
end

return protocol
