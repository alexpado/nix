local now = 200000
os = { time = function() return now end }
local pw = "fixture-secret"
local sid = "fixture-session-id"
local config = { server = "", resolvers = {}, interval = 30 }
local calls, processes = {}, {}
local snapshot, pendingHTTP, offline

local function noSecrets(value)
    if type(value) == "string" then
        assert(not value:find(pw, 1, true) and not value:find(sid, 1, true), "secret in shared snapshot")
    elseif type(value) == "table" then
        for key, item in pairs(value) do noSecrets(key); noSecrets(item) end
    end
end

noctalia = {
    pluginDir = function() return "/fixture" end,
    setUpdateInterval = function(ms) assert(ms == 2000) end,
    getConfig = function(key) return config[key] end,
    getSetting = function(key) assert(key == "shell.offline_mode"); return offline end,
    json = {
        encode = function(value) assert(value.password == pw); return "encoded-fixture-secret" end,
        decode = function(value)
            if value == "session" then return { session = { valid = true, sid = sid, validity = 600 } } end
            if value == "summary" then return {
                queries = { total = 100, blocked = 10, percent_blocked = 10, forwarded = 70, cached = 20 },
                clients = { active = 3, total = 9 }, gravity = { domains_being_blocked = 1200 },
            } end
            if value == "blocking" then return { blocking = "enabled" } end
            if value == "history" then return { history = {
                { timestamp = 190000, total = 10, blocked = 3 },
                { timestamp = 190600, total = 20, blocked = 4 },
            } } end
            if value == "pihole-dns" or value == "other-dns" then return {
                source = "resolv.conf", targets = { "192.0.2.10" },
                scopes = { { interface = "system", addresses = {
                    if value == "pihole-dns" then "192.0.2.10" else "192.0.2.11",
                }, domains = {}, defaultRoute = true } },
            } end
            error("malformed fixture")
        end,
    },
    state = {
        set = function(key, value) assert(key == "snapshot"); noSecrets(value); snapshot = value end,
    },
    runAsync = function(argv, callback, timeout)
        assert(type(argv) == "table" and argv[1] == "/fixture/pihole-helper" and timeout == 5500)
        assert(argv[2] == "dns" or argv[2] == "credential" or argv[2] == "tls")
        noSecrets(argv)
        table.insert(processes, { argv = argv, callback = callback })
        return true
    end,
    http = function(request, callback)
        assert(not pendingHTTP, "overlapping HTTP requests")
        assert(request.follow_redirects == false and not request.allow_insecure_tls)
        local origin, path = request.url:match("^(https://[%a.]+)(/api/.*)$")
        assert(origin == "https://one.example" or origin == "https://two.example")
        if request.method == "POST" then
            assert(path == "/api/auth" and request.body == "encoded-fixture-secret")
            for _, header in ipairs(request.headers) do assert(not header:find("X-FTL-SID", 1, true)) end
        else
            assert(request.body == nil and request.headers[2] == "X-FTL-SID: " .. sid)
            if request.method == "DELETE" then assert(path == "/api/auth")
            else
                assert(request.method == "GET" and (path == "/api/stats/summary" or path == "/api/dns/blocking"
                    or path == "/api/history"))
            end
        end
        table.insert(calls, { path = path, method = request.method, origin = origin })
        pendingHTTP = callback
        return true
    end,
}

local function process(kind, code, stdout, extra)
    local index
    for i, current in ipairs(processes) do
        if current.argv[2] == kind then index = i; break end
    end
    assert(index, "missing " .. kind .. " request")
    local current = table.remove(processes, index)
    local result = extra or {}
    result.exitCode, result.stdout = code, stdout
    current.callback(result)
    return current.argv
end

local function reply(status, body, ok)
    assert(pendingHTTP, "missing HTTP request")
    local callback = pendingHTTP
    pendingHTTP = nil
    callback({ status = status, body = body, ok = ok ~= false })
end

local function advance(seconds)
    now += seconds
    update()
end

loadService()
assert(snapshot.api == "unconfigured" and snapshot.dns.reason == "missing-addresses")
update()
assert(#calls == 0 and #processes == 0)
config.server = "https://user:password@one.example"
onConfigChanged()
update()
assert(snapshot.api == "invalid-config" and #calls == 0 and #processes == 0)

config.server = "https://ONE.example:443/"
onConfigChanged()
update()
assert(process("credential", 11)[3] == "https://one.example")
assert(snapshot.api == "keyring-locked")
advance(119)
assert(#processes == 0)
advance(1)
process("credential", 10)
assert(snapshot.api == "keyring-missing")
advance(240)
process("credential", 0, pw)
reply(401, "bad-password")
assert(snapshot.api == "authentication")
advance(480)
process("credential", 0, pw)
reply(200, "session")
reply(200, "summary")
reply(200, "blocking")
reply(200, "bad-history")
assert(snapshot.api == "reachable" and snapshot.summary.clients == 3 and snapshot.summary.domains == 1200)
assert(snapshot.historyStatus == "unavailable" and not snapshot.history)

config.resolvers = { "192.0.2.10" }
onConfigChanged()
advance(30)
process("dns", 0, "other-dns")
assert(snapshot.dns.status == "other" and snapshot.api == "reachable")
assert(calls[#calls].path == "/api/stats/summary")
update()
assert(pendingHTTP and #processes == 0)
reply(200, "summary")
reply(200, "bad-blocking")
assert(snapshot.summary.blocked == 10 and snapshot.blockingStatus == "unavailable")

advance(30)
process("dns", 0, "pihole-dns")
reply(0, "", false)
process("tls", 13)
assert(snapshot.api == "tls-failure" and snapshot.dns.status == "pihole" and snapshot.summary.total == 100)
local failedAt = #calls
advance(119)
process("dns", 0, "pihole-dns")
assert(#calls == failedAt)
advance(1)
reply(0, "", false)
process("tls", 14)
assert(snapshot.api == "timeout")
advance(240)
process("dns", 0, "other-dns")
reply(401, "")
process("credential", 0, pw)
reply(200, "session")
reply(200, "summary")
reply(200, "blocking")
reply(200, "history")
assert(snapshot.api == "reachable" and snapshot.history.points[1].allowed == 7)
assert(snapshot.dns.status == "other")

-- Returning from a network change updates DNS even during an API request.
advance(30)
process("dns", 0, "pihole-dns")
assert(snapshot.dns.status == "pihole" and pendingHTTP ~= nil)
config.server = "https://two.example"
onConfigChanged()
update()
assert(snapshot.origin == config.server and not snapshot.summary and not snapshot.history)
reply(200, "summary")
assert(not snapshot.summary)
update()
assert(calls[#calls].method == "DELETE" and calls[#calls].origin == "https://one.example")
reply(204, "")
update()
assert(process("credential", 0, pw)[3] == config.server)
reply(200, "session")
reply(200, "summary")
reply(200, "blocking")
reply(200, "history")
assert(snapshot.api == "reachable")

advance(601)
process("dns", 0, "other-dns")
process("credential", 0, pw)
reply(200, "session")
reply(200, "summary")
reply(200, "blocking")
reply(200, "history")

offline = true
local beforeOffline = #calls
advance(30)
process("dns", 0, "pihole-dns")
assert(#calls == beforeOffline and snapshot.api == "offline" and snapshot.dns.status == "pihole")
offline = false
update()
reply(200, "invalid-summary")
assert(snapshot.api == "invalid-response" and snapshot.summary.total == 100)

onExit()
assert(calls[#calls].method == "DELETE" and calls[#calls].origin == "https://two.example")
reply(204, "")
