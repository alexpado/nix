local now = os.time()
local payload, tree
local generation, reads, renders, closes = 0, 0, 0, 0
local ticks, decodeFails
os = { time = function() return now end }
noctalia = {
    readFile = function(path)
        assert(path == "/run/gitops-status/status.json")
        reads += 1
        return payload and tostring(generation)
    end,
    json = { decode = function()
        if decodeFails then error("malformed fixture") end
        return payload
    end },
    formatTime = function(_, value) return tostring(value) end,
}
panel = {
    render = function(value) renders += 1; tree = value end,
    setWantsSecondTicks = function(value) ticks = value end,
    close = function() closes += 1; onClose() end,
}
ui = {}
for _, name in ipairs({ "row", "column", "label", "button", "separator", "scroll" }) do
    ui[name] = function(props, children) return { kind = name, props = props, children = children or {} } end
end

local function find(node, condition)
    if condition(node) then return node end
    for _, child in ipairs(node.children) do
        local found = find(child, condition)
        if found then return found end
    end
end

local function hasText(text)
    return find(tree, function(node)
        return type(node.props.text) == "string" and node.props.text:find(text, 1, true) ~= nil
    end) ~= nil
end

local function advance()
    now += 2
    generation += 1
    update()
end

onOpen()
assert(hasText("GitOps status unavailable") and ticks == true)
assert(hasText("approval not checked"))
payload = { version = 1, observedAt = now, remoteState = "fresh", updateAvailable = true, checkedAt = now }
advance()
assert(hasText("No comparison available"))
decodeFails = true
advance()
assert(hasText("GitOps status unavailable"))
decodeFails = false
payload.remoteState = {}
advance()
assert(hasText("Main status unavailable"))

local base, tip = string.rep("a", 40), string.rep("b", 40)
payload.host = "fixture-host"
payload.remoteState = "fresh"
payload.rebootRequired = true
payload.pendingRevision = base
payload.remoteRevision = tip
payload.comparisonRevision = base
payload.lastSeenAt = now - 20
payload.comparison = { repository = "https://github.com/fixture/nix.git", base = base, target = tip, status = "pending" }
advance()
assert(hasText("fixture-host · main") and hasText("Pending: aaaaaaaaaaaa") and hasText("Reboot required"))
assert(hasText("Waiting for a comparison"))
payload.comparison.status = "rate-limited"
advance()
assert(hasText("rate-limited") and not hasText("0 incoming"))
payload.comparison.status = "current"
payload.comparison.checkedAt = now
payload.comparison.incoming = 6
payload.comparison.outgoing = 1
payload.comparison.relationship = "diverged"
payload.comparison.truncated = true
payload.comparison.commits = {
    { sha = tip, subject = "<img src=secret>", body = "**Literal description**", author = "Fixture", timestamp = now },
    { sha = "invalid", subject = "Invalid commit" },
}
advance()
assert(hasText("6 incoming") and hasText("1 outgoing") and hasText("diverged"))
assert(hasText("fixture/nix"))
assert(hasText("Showing the first 1") and not hasText("Invalid commit"))
assert(hasText("<img src=secret>") and not hasText("**Literal description**"))
local scroll = find(tree, function(node) return node.kind == "scroll" end)
local commit = find(scroll, function(node) return node.props.key == tip end)
commit.props.onClick()
assert(hasText("**Literal description**"))
commit.props.onClick()
assert(not hasText("**Literal description**"))
local sameRenders = renders
now += 2
update()
assert(renders == sameRenders)

payload.comparison.incoming = 0
payload.comparison.relationship = "behind"
payload.comparison.commits = {}
advance()
assert(hasText("0 incoming") and hasText("No incoming commits"))
payload.remoteState = "offline"
advance()
assert(hasText("No current comparison") and not hasText("0 incoming"))
payload.remoteState = "fresh"
payload.checkedAt = now
payload.observedAt = now
advance()
assert(hasText("No incoming commits"))
payload.checkedAt = now - 1801
advance()
assert(hasText("Main status stale") and not hasText("0 incoming"))
payload.checkedAt = now
payload.observedAt = now
advance()
now += 1801
update()
assert(hasText("GitOps status stale") and not hasText("0 incoming"))

local close = find(tree, function(node) return node.props.glyph == "close" end)
close.props.onClick()
local before = reads
advance()
assert(closes == 1 and reads == before)
