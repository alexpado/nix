local resolver = {}

local function strings(value, limit, maxLength)
    if type(value) ~= "table" or #value > limit then return false end
    for key, item in pairs(value) do
        if type(key) ~= "number" or key % 1 ~= 0 or key < 1 or key > #value
            or type(item) ~= "string" or #item == 0 or #item > maxLength then return false end
    end
    return true
end

local function validScope(scope)
    return type(scope) == "table" and type(scope.interface) == "string" and #scope.interface <= 16
        and type(scope.defaultRoute) == "boolean" and strings(scope.addresses, 48, 64)
        and strings(scope.domains, 48, 253)
end

function resolver.classify(data)
    local function unknown(reason)
        return { status = "unknown", reason = reason }
    end
    if type(data) ~= "table" then return unknown("resolver-unknown") end
    if data.error == "missing-addresses" or data.error == "invalid-addresses" then
        return unknown(data.error)
    end
    if not strings(data.targets, 16, 64) or #data.targets == 0
        or type(data.scopes) ~= "table" or #data.scopes > 49
        or (data.source ~= "resolv.conf" and data.source ~= "systemd-resolved") then
        return unknown("resolver-unknown")
    end

    local target = {}
    for _, address in ipairs(data.targets) do target[address] = true end
    local root, configured = false, false
    for _, scope in ipairs(data.scopes) do
        if not validScope(scope)
            or (#scope.addresses == 0 and #scope.domains ~= 0) then return unknown("ambiguous-routing") end
        configured = configured or #scope.addresses > 0
        for _, domain in ipairs(scope.domains) do root = root or domain == "." end
    end

    local seenDefault, piholeDefault, otherDefault, piholeScoped, otherScoped = false, false, false, false, false
    local evidence = {}
    local scopes = data.scopes
    -- resolved only uses its fallback set in the absence of other DNS information.
    if not configured and type(data.fallback) == "table" then
        if #data.fallback > 1 then return unknown("ambiguous-routing") end
        scopes = data.fallback
    end
    for _, scope in ipairs(scopes) do
        if not validScope(scope) then return unknown("ambiguous-routing") end
        local default, domains = not root and scope.defaultRoute == true, {}
        for _, domain in ipairs(scope.domains) do
            if domain == "." then default = true else table.insert(domains, domain) end
        end
        if default or #domains > 0 then
            table.insert(evidence, {
                interface = scope.interface, default = default, domains = domains,
                addresses = scope.addresses,
            })
            for _, address in ipairs(scope.addresses) do
                if default then
                    seenDefault = true
                    if target[address] then piholeDefault = true else otherDefault = true end
                end
                if #domains > 0 then
                    if target[address] then piholeScoped = true else otherScoped = true end
                end
            end
        end
    end

    local status
    if piholeDefault and not otherDefault and not otherScoped then status = "pihole"
    elseif piholeDefault or piholeScoped then status = "mixed"
    elseif seenDefault then status = "other"
    else status = "unknown" end
    return { status = status, reason = if status == "unknown" then "ambiguous-routing" else nil,
        source = data.source, evidence = evidence }
end

return resolver
