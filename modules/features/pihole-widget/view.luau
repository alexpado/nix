local view = {}
local statuses = {
    ["unconfigured"] = "Pi-hole API not configured",
    ["invalid-config"] = "Invalid HTTPS server origin",
    ["connecting"] = "Connecting to Pi-hole",
    ["reachable"] = "Pi-hole API reachable",
    ["unreachable"] = "Pi-hole API unreachable",
    ["timeout"] = "Pi-hole connection timed out",
    ["tls-failure"] = "Pi-hole TLS verification or handshake failed",
    ["authentication"] = "Pi-hole rejected the credentials or session",
    ["keyring-missing"] = "No Pi-hole app password in the keyring",
    ["keyring-locked"] = "Pi-hole keyring entry is locked",
    ["keyring-unavailable"] = "Pi-hole keyring entry could not be read",
    ["http-error"] = "Pi-hole returned an unexpected HTTP status",
    ["rate-limited"] = "Pi-hole API rate limited",
    ["invalid-response"] = "Invalid Pi-hole API response",
    ["offline"] = "Noctalia is offline",
}
local dnsLabels = {
    pihole = "Pi-hole only",
    mixed = "Mixed or split DNS",
    other = "Other resolvers",
    unknown = "DNS unknown",
}
local reasons = {
    ["missing-addresses"] = "Configure the Pi-hole resolver addresses in plugin settings.",
    ["invalid-addresses"] = "One or more resolver addresses are invalid. Use IPv4 or IPv6 literals.",
    ["checking"] = "Reading local system DNS configuration.",
    ["resolver-unknown"] = "System DNS could not be read or uses an unsupported resolver.",
    ["ambiguous-routing"] = "System DNS routing could not be determined confidently.",
}

function view.snapshot()
    local value = noctalia.state.get("snapshot")
    return if type(value) == "table" then value else { dns = { status = "unknown" } }
end

function view.apiStatus(status)
    if status.api == "reachable"
        and (status.blockingStatus == "unavailable" or status.historyStatus == "unavailable") then
        return "Pi-hole API reachable · partial data"
    end
    return statuses[status.api] or "Waiting for Pi-hole monitor"
end

function view.dnsLabel(dns)
    return dnsLabels[dns.status] or dnsLabels.unknown
end

function view.dnsReason(dns)
    return reasons[dns.reason]
end

function view.isUnreachable(state)
    return state == "unreachable" or state == "timeout" or state == "tls-failure" or state == "offline"
end

function view.fresh(sample, seconds)
    local now = os.time()
    return sample ~= nil and type(sample.at) == "number" and sample.at <= now and now - sample.at <= seconds
end

function view.summaryFresh(status)
    return status.api == "reachable" and view.fresh(status.summary, (status.interval or 30) * 2 + 10)
end

function view.blockingLabel(status)
    local blocking = status.blocking
    if not blocking then return "Blocking status unknown" end
    local labels = { enabled = "Blocking enabled", disabled = "Blocking disabled",
        failed = "Blocking failure reported by Pi-hole", unknown = "Blocking status unknown" }
    local text = labels[blocking.value] or labels.unknown
    if status.blockingStatus ~= "current" or not view.summaryFresh(status)
        or not view.fresh(blocking, (status.interval or 30) * 2 + 10) then
        text = text .. " (last known)"
    end
    return text
end

function view.number(value)
    return if type(value) == "number" then string.format("%.0f", value) else "—"
end

function view.percent(value)
    return if type(value) == "number" then string.format("%.1f%%", value) else "—"
end

function view.time(value)
    return if type(value) == "number" then noctalia.formatTime("{:%Y-%m-%d %H:%M}", value) else "—"
end

return view
