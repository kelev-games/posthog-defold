local M = {}

local function object(value, null)
    if type(value) == "table" and value ~= null then return value end
end

local function nonempty(value)
    return type(value) == "string" and value ~= ""
end

local function present(value, null)
    return value ~= nil and value ~= null
end

local function payload(io, value)
    if not present(value, io.null) then return nil end
    if type(value) ~= "string" then return value end
    local ok, decoded = pcall(io.decode, value)
    if ok and present(decoded, io.null) then return decoded end
    if not ok then print("posthog-defold: invalid feature flag payload") end
end

local uuid_pattern = "^" .. ("%x"):rep(8) .. "%-" .. ("%x%x%x%x%-"):rep(3) .. ("%x"):rep(12) .. "$"

local function read_record(io, record, response)
    if record.failed == true then return end
    local metadata = object(record.metadata, io.null) or {}
    local reason = object(record.reason, io.null) or {}
    local value = record.value
    if value == io.null then
        value = nil
    elseif value == nil then
        if nonempty(record.variant) then
            value = record.variant
        elseif type(record.enabled) == "boolean" then
            value = record.enabled
        else
            return
        end
    end

    local variant, experiment = nil, false
    if metadata.config_version == 2 then
        if reason.code == "experiment_split" and metadata.rule_type == "experiment"
            and type(metadata.rule_id) == "string" and metadata.rule_id:match(uuid_pattern)
            and nonempty(metadata.variant_key) then
            variant, experiment = metadata.variant_key, true
        end
    elseif nonempty(value) then
        variant = value
    end
    return {
        value = value,
        variant = variant,
        experiment = experiment,
        rule_id = experiment and metadata.rule_id or nil,
        payload = payload(io, metadata.payload),
        request_id = nonempty(response.requestId) and response.requestId or nil,
        evaluated_at = type(response.evaluatedAt) == "number" and response.evaluatedAt or nil,
        id = type(metadata.id) == "number" and metadata.id or nil,
        version = type(metadata.version) == "number" and metadata.version or nil,
    }
end

function M.parse(io, body, previous)
    local ok, response = pcall(io.decode, body)
    if not ok or not object(response, io.null) then return nil, "invalid_flags_response" end
    local flags = object(response.flags, io.null)
    local legacy = object(response.featureFlags, io.null)
    if not flags and not legacy then return nil, "invalid_flags_response" end
    for _, limited in ipairs(object(response.quotaLimited, io.null) or {}) do
        if limited == "feature_flags" then return nil, "flags_quota_limited" end
    end

    local result = {}
    if response.errorsWhileComputingFlags == true then
        for key, entry in pairs(previous) do result[key] = entry end
    end
    local payloads = object(response.featureFlagPayloads, io.null) or {}
    for key, value in pairs(legacy or {}) do
        if type(key) == "string" and (type(value) == "boolean" or type(value) == "string") then
            result[key] = {
                value = value,
                variant = nonempty(value) and value or nil,
                payload = payload(io, payloads[key]),
                request_id = nonempty(response.requestId) and response.requestId or nil,
            }
        end
    end
    for key, entry in pairs(flags or {}) do
        if type(key) == "string" and object(entry, io.null) then
            result[key] = read_record(io, entry, response)
        end
    end
    return result
end

function M.copy(value, null)
    if type(value) ~= "table" or value == null then return value end
    local result = {}
    for key, item in pairs(value) do result[key] = M.copy(item, null) end
    return result
end

return M
