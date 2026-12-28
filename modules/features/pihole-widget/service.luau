local protocol = require("./protocol.luau")
local resolver = require("./resolver.luau")
local api = noctalia
local helper = api.pluginDir() .. "/pihole-helper"

local generation, dnsGeneration = 0, 0
local origin, originStatus
local addresses, addressKey = {}, nil
local interval = 30
local nextAPI, nextDNS, nextHistory = 0, 0, 0
local failures, historyFailures = 0, 0
local apiBusy, dnsBusy, stopped = false, false, false
local session, retired
local summary, blocking, history
local blockingStatus, historyStatus = "pending", "pending"
local apiStatus = "unconfigured"
local dns = { status = "unknown", reason = "missing-addresses" }
local lastTick

local function publish()
    api.state.set("snapshot", {
        origin = origin, api = apiStatus, summary = summary, blocking = blocking,
        blockingStatus = blockingStatus, history = history, historyStatus = historyStatus,
        dns = dns, interval = interval,
    })
end

local function offline()
    return api.getSetting("shell.offline_mode") == true
end

-- A pinned runtime may report a launch failure immediately or in its callback.
local function once(callback)
    local called = false
    return function(value)
        if not called then
            called = true
            callback(value)
        end
    end
end

local function run(argv, callback)
    local complete = once(callback)
    if not api.runAsync(argv, complete, 5500) then complete(nil) end
end

local endpoints = {
    login = { "POST", "/api/auth" },
    logout = { "DELETE", "/api/auth" },
    summary = { "GET", "/api/stats/summary" },
    blocking = { "GET", "/api/dns/blocking" },
    history = { "GET", "/api/history" },
}

local function request(target, endpoint, sid, body, callback)
    local method, path = unpack(endpoints[endpoint])
    local headers = { "Accept: application/json" }
    if sid then table.insert(headers, "X-FTL-SID: " .. sid) end
    if body then table.insert(headers, "Content-Type: application/json") end
    local complete = once(callback)
    if offline() or not api.http({
        url = target .. path, method = method, body = body, headers = headers, follow_redirects = false,
    }, complete) then
        complete(nil)
    end
end

local function retire(value)
    if value then retired = value end
end

local function backoff(attempt)
    return math.min(900, 120 * 2 ^ math.min(3, attempt - 1))
end

local function failure(response)
    if not response then return "unreachable" end
    if response.ok ~= true then
        return if type(response.status) == "number" and response.status > 0 then "invalid-response" else "unreachable"
    end
    if response.status == 401 or response.status == 403 then return "authentication" end
    if response.status == 429 then return "rate-limited" end
    if response.status ~= 200 then return "http-error" end
    return nil
end

local function configure()
    local configured = api.getConfig("server")
    local newOrigin = protocol.origin(configured)
    local newStatus = if newOrigin then "connecting"
        elseif configured == nil or configured == "" then "unconfigured"
        else "invalid-config"
    local seconds = api.getConfig("interval")
    interval = if type(seconds) == "number" and seconds % 1 == 0 then math.clamp(seconds, 30, 600) else 30
    if newOrigin ~= origin or newStatus ~= originStatus then
        generation += 1
        retire(session)
        session = nil
        origin, originStatus, apiStatus = newOrigin, newStatus, newStatus
        summary, blocking, history = nil, nil, nil
        blockingStatus, historyStatus = "pending", "pending"
        nextAPI, nextHistory, failures, historyFailures = 0, 0, 0, 0
    end

    local requested = api.getConfig("resolvers")
    local configuredAddresses, invalid = {}, false
    if type(requested) == "table" and #requested <= 16 then
        for _, address in ipairs(requested) do
            if type(address) ~= "string" or #address > 64 or not address:match("^[%w%.:%_%%%-]+$") then
                invalid = true
                break
            end
            table.insert(configuredAddresses, address)
        end
    else
        invalid = requested ~= nil
    end
    local key = if invalid then "!" else table.concat(configuredAddresses, ",")
    if key ~= addressKey then
        dnsGeneration += 1
        addresses = if invalid then {} else configuredAddresses
        addressKey, nextDNS = key, 0
        dns = { status = "unknown", reason = if invalid then "invalid-addresses"
            elseif #addresses > 0 then "checking" else "missing-addresses" }
    end
    publish()
end

local function sampleDNS()
    local token = dnsGeneration
    local args = { helper, "dns" }
    for _, address in ipairs(addresses) do table.insert(args, address) end
    dnsBusy = true
    run(args, function(result)
        dnsBusy = false
        if stopped or token ~= dnsGeneration then return end
        nextDNS = os.time() + 10
        local value = result and result.exitCode == 0 and not result.stdoutTruncated
            and protocol.decode(api, result.stdout, 64 * 1024)
        dns = resolver.classify(value)
        publish()
    end)
end

local function sampleAPI()
    local token, target = generation, origin
    local authenticated = false
    local function live() return not stopped and generation == token end
    local function finish(problem)
        apiBusy = false
        if not live() then return end
        failures = if problem then failures + 1 else 0
        apiStatus = problem or "reachable"
        nextAPI = os.time() + (if problem then backoff(failures) else interval)
        publish()
    end

    local function diagnose()
        if offline() then finish("offline"); return end
        run({ helper, "tls", target }, function(result)
            local code = result and result.exitCode
            finish(if code == 13 then "tls-failure"
                elseif code == 14 or (result and result.timedOut) then "timeout"
                else "unreachable")
        end)
    end

    local function expireOnUnauthorized(response)
        if response and response.status == 401 then session = nil end
    end

    local function get(endpoint, callback)
        request(target, endpoint, session.sid, nil, function(response)
            if not live() then finish(); return end
            expireOnUnauthorized(response)
            if not failure(response) and session then session.expires = os.time() + session.validity end
            if offline() then finish("offline"); return end
            callback(response)
        end)
    end

    local function fetchHistory()
        if not session or os.time() < nextHistory then finish(); return end
        get("history", function(response)
            local points
            if not failure(response) then points = protocol.history(protocol.decode(api, response.body, 128 * 1024)) end
            historyFailures = if points then 0 else historyFailures + 1
            historyStatus = if points then "current" else "unavailable"
            nextHistory = os.time() + (if points then 300 else math.max(300, backoff(historyFailures)))
            if points then history = { at = os.time(), points = points } end
            finish()
        end)
    end

    local function fetchBlocking()
        get("blocking", function(response)
            local value
            if not failure(response) then value = protocol.blocking(protocol.decode(api, response.body, 4096)) end
            blockingStatus = if value then "current" else "unavailable"
            if value then blocking = { at = os.time(), value = value } end
            publish()
            fetchHistory()
        end)
    end

    local authenticate
    local function fetchSummary()
        get("summary", function(response)
            if response and response.status == 401 and not authenticated then authenticate(); return end
            local problem = failure(response)
            if problem == "unreachable" then diagnose(); return end
            if problem then finish(problem); return end
            local sample = protocol.summary(protocol.decode(api, response.body, 32 * 1024))
            if not sample then finish("invalid-response"); return end
            sample.at = os.time()
            summary, apiStatus = sample, "reachable"
            blockingStatus = "pending"
            publish()
            fetchBlocking()
        end)
    end

    authenticate = function()
        authenticated = true
        run({ helper, "credential", target }, function(result)
            if not live() then finish(); return end
            local code = result and result.exitCode
            if code == 10 then finish("keyring-missing"); return end
            if code == 11 then finish("keyring-locked"); return end
            if code ~= 0 or result.stdoutTruncated or type(result.stdout) ~= "string"
                or #result.stdout == 0 or #result.stdout > 256 then
                finish("keyring-unavailable")
                return
            end
            local body = api.json.encode({ password = result.stdout })
            result.stdout = nil
            if not body then finish("keyring-unavailable"); return end
            request(target, "login", nil, body, function(response)
                local problem = failure(response)
                local sid, validity
                if not problem then sid, validity = protocol.session(protocol.decode(api, response.body, 4096)) end
                if not live() then
                    if sid and not stopped then retire({ origin = target, sid = sid }) end
                    finish()
                elseif problem == "unreachable" then
                    diagnose()
                elseif problem or not sid then
                    finish(problem or "invalid-response")
                else
                    session = { origin = target, sid = sid, validity = validity, expires = os.time() + validity }
                    fetchSummary()
                end
            end)
        end)
    end

    apiBusy = true
    if not summary then apiStatus = "connecting"; publish() end
    if session and os.time() < session.expires then
        fetchSummary()
    else
        session = nil
        authenticate()
    end
end

function update()
    if stopped then return end
    local now = os.time()
    if lastTick and now < lastTick then
        nextAPI, nextHistory, nextDNS = now, now, now
        generation += 1
        retire(session)
        session = nil
        summary, blocking, history = nil, nil, nil
        blockingStatus, historyStatus = "pending", "pending"
        apiStatus = originStatus
        publish()
    end
    lastTick = now
    if not dnsBusy and #addresses > 0 and now >= nextDNS then sampleDNS() end
    if offline() then
        if origin and apiStatus ~= "offline" then apiStatus = "offline"; publish() end
        return
    end
    if apiBusy then return end
    if retired then
        local previous = retired
        retired, apiBusy = nil, true
        request(previous.origin, "logout", previous.sid, nil, function() apiBusy = false end)
    elseif origin and now >= nextAPI then
        sampleAPI()
    end
end

function onConfigChanged()
    configure()
end

function onResume()
    nextDNS = 0
    if failures == 0 then nextAPI = 0 end
end

function onExit()
    stopped = true
    local previous = session or retired
    session, retired = nil, nil
    if previous and not apiBusy then request(previous.origin, "logout", previous.sid, nil, function() end) end
end

api.setUpdateInterval(2000)
configure()
