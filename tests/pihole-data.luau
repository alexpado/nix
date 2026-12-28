assert(protocol.origin("https://DNS.example:443/") == "https://dns.example")
assert(protocol.origin("https://[2001:DB8::1]:8443") == "https://[2001:db8::1]:8443")
for _, bad in ipairs({
    "http://dns.example", "https://user:pass@dns.example", "https://dns.example/api",
    "https://dns.example?sid=foo", "https://dns.example#admin", "https://dns.example:65536",
    "https://dns.example\\@other.example", "https://dns.example/%2f", "https://127.000.0.1",
    "https://[2001:::1]", "https://0x7f000001", "https://foo.01", "https://bad-.example",
}) do
    assert(protocol.origin(bad) == nil, bad)
end
assert(protocol.summary({ queries = { total = 0, blocked = 0, percent_blocked = 0 } }).total == 0)
assert(not protocol.summary({ queries = { total = 2, blocked = 1, percent_blocked = 5 } }))
assert(not protocol.session({ session = { valid = true, sid = "abc\r\nInvalid: a", validity = 400 } }))
assert(not protocol.history({ history = { { timestamp = 3, total = 0, blocked = 1 } } }))
assert(not protocol.history({ history = { { timestamp = 3, total = 1, blocked = 1 },
    { timestamp = 2, total = 0, blocked = 0 } } }))
assert(#protocol.history({ history = {} }) == 0)

local v4, v6, other = "192.0.2.10", "2001:db8::10", "192.0.2.2"
local data = { source = "systemd-resolved", targets = { v4, v6 } }
local function scope(name, addresses, defaultRoute, domains)
    return { interface = name, addresses = addresses, defaultRoute = defaultRoute, domains = domains or {} }
end
local function expect(state, scopes, fallback)
    data.scopes, data.fallback = scopes, fallback
    local result = resolver.classify(data)
    assert(result.status == state, result.status .. " != " .. state)
    return result.evidence
end
expect("pihole", { scope("home", { v4, v6 }, true) })
expect("other", { scope("hotel", { other }, true), scope("unused", { v4 }, false) })
expect("mixed", { scope("hotel", { other }, true), scope("vpn", { v4, v6 }, false, { "example.test" }) })
expect("pihole", { scope("hotel", { other }, true), scope("vpn", { v6 }, false, { "." }) })
expect("mixed", { scope("wifi", { v4, other }, true) })
expect("mixed", { scope("home", { v4 }, true), scope("other", { other }, false, { "example.test" }) })
expect("mixed", { scope("wifi", { other }, true), scope("vpn", { v4 }, true) })
expect("other", {}, { scope("fallback", { other }, true) })
expect("pihole", { scope("home", { v4 }, true) }, { scope("unused-fallback", { other }, true) })
expect("unknown", { scope("ambiguous", {}, true, { "example.test" }) })
expect("unknown", { "malformed scope" })
expect("unknown", {})
assert(resolver.classify({ error = "resolver-unknown" }).status == "unknown")
assert(resolver.classify({ error = "missing-addresses" }).reason == "missing-addresses")
