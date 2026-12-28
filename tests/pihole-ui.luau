local now, text, glyph, tooltip = 200000
local state, visible, tree, watched, closeCount = {}, nil, nil, nil, 0
local hide, metric = false, "percent"
local toggles = {}
os = { time = function() return now end }
noctalia = {
    state = {
        get = function(key) assert(key == "snapshot"); return state end,
        watch = function(key, callback) assert(key == "snapshot"); watched = callback end,
    },
    getConfig = function(key)
        if key == "hide_unreachable" then return hide end
        assert(key == "metric")
        return metric
    end,
    setUpdateInterval = function(ms) assert(ms == 2000) end,
    formatTime = function(_, value) return tostring(value) end,
    togglePanel = function(id) table.insert(toggles, id) end,
}
barWidget = {
    setVisible = function(value) visible = value end,
    setGlyph = function(value) glyph = value end,
    setGlyphColor = function() end,
    setText = function(value) text = value end,
    setTooltip = function(value) tooltip = value end,
}
panel = {
    render = function(value) tree = value end,
    setWantsSecondTicks = function(value) assert(value == true) end,
    close = function() closeCount += 1; onClose() end,
}
ui = {}
for _, name in ipairs({ "row", "column", "label", "button", "separator", "scroll", "graph" }) do
    ui[name] = function(props, children) return { kind = name, props = props, children = children or {} } end
end

loadWidget()
update()
assert(visible and text == "" and tooltip:find("Waiting for Pi%-hole"))
state = {
    api = "reachable",
    dns = { status = "other", source = "resolv.conf", evidence = {
        { interface = "wlan0", default = true, addresses = { "192.0.2.21" }, domains = {} },
    } },
    summary = { at = now, total = 100, percent = 15, blocked = 15, clients = 3, domains = 1450 },
    blocking = { at = now, value = "enabled" }, blockingStatus = "current",
    historyStatus = "current", history = { at = now, points = {
        { timestamp = now - 600, allowed = 12, blocked = 3 },
        { timestamp = now, allowed = 5, blocked = 2 },
    } },
}
update()
assert(text == "15.0% · Other DNS" and glyph == "network" and tooltip:find("Pi%-hole API reachable"))
state.dns.status = "unknown"
update()
assert(text == "15.0% · DNS ?" and glyph == "help")
state.dns.status = "pihole"
metric = "clients"
update()
assert(text == "3" and glyph == "shield-check")
state.blocking.value = "disabled"
update()
assert(text == "Off · 3" and tooltip:find("Blocking disabled"))
state.blockingStatus = "unavailable"
update()
assert(text == "3" and tooltip:find("last known") and tooltip:find("partial data"))
state.api = "authentication"
update()
assert(text == "Stale" and glyph == "lock" and tooltip:find("Pi%-hole rejected"))
state.api = "tls-failure"
update()
assert(text == "Stale" and tooltip:find("Pi%-hole TLS") and tooltip:find("Pi%-hole only"))
hide = true
update()
assert(not visible and text == "" and tooltip == "")
onClick()
assert(#toggles == 1 and toggles[1] == "alexpado/pihole:details")

local function find(node, condition)
    if condition(node) then return node end
    for _, child in ipairs(node.children) do
        local found = find(child, condition)
        if found then return found end
    end
end

local function contains(text)
    return find(tree, function(node)
        return type(node.props.text) == "string" and node.props.text:find(text, 1, true) ~= nil
    end) ~= nil
end

loadPanel()
assert(watched)
onOpen()
assert(contains("Last known statistics") and contains("Aggregate activity (last known)"))
assert(contains("Local DNS · Pi-hole only") and contains("192.0.2.21"))
local graph = find(tree, function(node) return node.kind == "graph" end)
assert(graph.props.values[1] == 1 and graph.props.values2[1] == 0.25)
assert(contains("Not blocked") and contains("Blocked"))
state.api = "reachable"
state.dns.status = "mixed"
watched()
assert(not contains("Last known statistics") and contains("Mixed or split DNS"))
assert(contains("Active clients (24 h): 3") and contains("Blocklist domains: 1450"))
now += 80
update()
assert(contains("Last known statistics"))
state.history.points = {}
watched()
assert(contains("No activity samples"))
state = { api = "unconfigured", dns = { status = "unknown", reason = "missing-addresses" } }
watched()
assert(contains("No statistics yet.") and contains("Configure the Pi-hole resolver addresses"))
local close = find(tree, function(node) return node.props.glyph == "close" end)
close.props.onClick()
local previousTree = tree
watched()
assert(closeCount == 1 and tree == previousTree and #toggles == 1)
