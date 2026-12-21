local normalize_timestamp = require "posthog.timestamp"
local flags = require "posthog.flags"
local queue = require "posthog.queue"
local platform = require "posthog.platform"

local Client = {}
Client.__index = Client

local exposure_capacity = 256
local active_clients = setmetatable({}, { __mode = "kv" })

local function new_stats()
    return {
        enqueued = 0, dispatches = 0, attempted_events = 0,
        http_success = 0, http_error = 0, transport_error = 0, save_failures = 0,
    }
end

local function increment(stats, key, amount)
    stats[key] = math.min(65535, stats[key] + (amount or 1))
end

local function number_option(config, name, default, minimum, maximum, integer)
    local value = config[name]
    if value == nil then return default end
    assert(type(value) == "number" and value >= minimum and value <= maximum
        and (not integer or value % 1 == 0), "invalid " .. name)
    return value
end

local function timestamp(now)
    local seconds = math.floor(now)
    return os.date("!%Y-%m-%dT%H:%M:%S", seconds)
        .. string.format(".%03dZ", math.floor((now - seconds) * 1000))
end

local function copy_properties(value, null, depth)
    local kind = type(value)
    if value == null or kind == "string" or kind == "boolean" then return value end
    if kind == "number" then
        assert(value > -math.huge and value < math.huge, "non-finite property")
        return value
    end
    assert(kind == "table" and depth <= 32, "invalid property or excessive nesting")
    local result, key_kind = {}
    for key, child in pairs(value) do
        local current_kind = type(key)
        assert((key_kind == nil or key_kind == current_kind)
            and (current_kind == "string" or (current_kind == "number" and key >= 1 and key % 1 == 0)),
            "invalid property key")
        key_kind = current_kind
        if current_kind == "number" or child ~= null then
            result[key] = copy_properties(child, null, depth + 1)
        end
    end
    return result
end

function Client.new(config, adapters)
    assert(type(config) == "table", "PostHog configuration is required")
    assert(type(config.project_token) == "string" and #config.project_token <= 256
        and config.project_token:match("^%S+$"), "invalid project_token")
    local host = config.host or "https://us.i.posthog.com"
    assert(type(host) == "string" and host:match("^https?://[^%s]+$")
        and not host:find("[?#]"), "invalid PostHog host")
    host = host:gsub("/+$", "")
    assert(host:match("^https?://[^/]+"), "invalid PostHog host")
    assert(config.enable_compression == nil or type(config.enable_compression) == "boolean", "invalid enable_compression")
    assert(config.storage_id == nil or type(config.storage_id) == "string", "invalid storage_id")
    assert(config.opted_out == nil or type(config.opted_out) == "boolean", "invalid opted_out")
    assert(config.paused == nil or type(config.paused) == "boolean", "invalid paused")
    assert(config.preload_flags == nil or type(config.preload_flags) == "boolean", "invalid preload_flags")
    assert(config.on_flags_loaded == nil or type(config.on_flags_loaded) == "function", "invalid on_flags_loaded")
    local self = setmetatable({
        stats = new_stats(),
        paused = config.paused == true,
        flags = {},
        exposures = {},
        exposure_slots = {},
        next_exposure_slot = 1,
        applied_variants = {},
        on_flags_loaded = config.on_flags_loaded,
        max_retries = number_option(config, "max_retries", math.huge, 0, 1000, true),
        flags_max_retries = number_option(config, "flags_max_retries", 1, 0, 5, true),
        flush_at = number_option(config, "flush_at", 20, 1, 1000, true),
        flush_interval = number_option(config, "flush_interval", 30, 1, 86400, false),
        max_queue_size = number_option(config, "max_queue_size", 1000, 1, 1000, true),
        max_batch_size = number_option(config, "max_batch_size", 50, 1, 1000, true),
        request_timeout = number_option(config, "request_timeout", 10, 1, 120, false),
        host = host,
        token = config.project_token,
        retry_count = 0,
        retry_at = 0,
    }, Client)
    self.batch_limit = self.max_batch_size
    self.io = adapters or platform.new(config, host)
    local scope = self.io.storage_scope or self.io
    local active = active_clients[scope]
    if active then return active end
    self.encoded_token = self.io.encode(self.token)

    local ok, state = pcall(self.io.load)
    if not ok or type(state) ~= "table" then return nil, "storage_load_failed" end
    if next(state) == nil then
        local saved, err = self:_save(self.io.uuid(), config.opted_out == true, {})
        if not saved then return nil, err end
    else
        local valid, bytes = queue.valid(state.events)
        if state.version ~= 1 or type(state.id) ~= "string" or #state.id ~= 36
            or type(state.opted_out) ~= "boolean" or not valid then
            return nil, "invalid_storage"
        end
        self.state, self.queue_bytes = state, bytes
    end
    self.opted_out = self.state.opted_out
    self.queue_bytes = self.queue_bytes or 0
    self.flush_at_time = self.io.now() + self.flush_interval
    active_clients[scope] = self
    if not self.opted_out and not self.paused and config.preload_flags ~= false then self:reload_flags() end
    return self
end

function Client:_save(id, opted_out, events)
    local state = { version = 1, id = id, opted_out = opted_out, events = events }
    local ok, saved = pcall(self.io.save, state)
    if not ok or saved ~= true then
        increment(self.stats, "save_failures")
        return nil, "storage_save_failed"
    end
    self.state = state
    return true
end

function Client:distinct_id()
    return self.state.id
end

function Client:is_opted_out()
    return self.opted_out
end

function Client:delivery_stats()
    local snapshot = {}
    for key, value in pairs(self.stats) do snapshot[key] = value end
    snapshot.queue_depth = #self.state.events
    local request = self.batch_request
    snapshot.in_flight = request and not request.obsolete and request.count or 0
    return snapshot
end

function Client:clear_queue()
    local saved, err = self:_save(self.state.id, self.state.opted_out, {})
    if not saved then return nil, err end
    self.queue_bytes = 0
    if self.batch_request then self.batch_request.obsolete = true end
    self.exposures, self.exposure_slots, self.next_exposure_slot = {}, {}, 1
    self.applied_variants = {}
    self.retry_count, self.retry_at, self.sequence_ended = 0, 0, false
    self.batch_limit = self.max_batch_size
    return true
end

local function notify(callback, success, err)
    if callback and not pcall(callback, success, err) then
        print("posthog-defold: feature flag callback failed")
    end
end

-- A temporary eligibility check is independent of durable consent. A batch
-- already sent may still acknowledge its prefix, but cannot start another.
function Client:pause()
    self.paused = true
    local request = self.flag_request
    self.flag_request = nil
    if request then
        for _, callback in ipairs(request.callbacks) do notify(callback, false, "paused") end
    end
    return true
end

function Client:resume(expected_distinct_id)
    if self.opted_out then return nil, "opted_out" end
    if self.state.id ~= expected_distinct_id then return nil, "installation_mismatch" end
    self.paused = false
    return true
end

function Client:opt_out()
    self.opted_out = true
    self.stats = new_stats()
    local flag_request = self.flag_request
    self.flag_request, self.flags = nil, {}
    self.exposures, self.exposure_slots, self.next_exposure_slot = {}, {}, 1
    self.applied_variants = {}
    if self.batch_request then self.batch_request.obsolete = true end
    local saved, err = self:_save(self.state.id, true, {})
    if saved then
        self.queue_bytes = 0
        self.retry_count, self.retry_at, self.sequence_ended = 0, 0, false
        self.batch_limit = self.max_batch_size
    end
    if flag_request then
        for _, callback in ipairs(flag_request.callbacks) do notify(callback, false, "opted_out") end
    end
    return saved, err
end

function Client:opt_in()
    if not self.opted_out then return true end
    local saved, err = self:_save(self.state.id, false, {})
    if not saved then return nil, err end
    self.opted_out = false
    self.queue_bytes = 0
    self.retry_count, self.retry_at, self.sequence_ended = 0, 0, false
    self.batch_limit = self.max_batch_size
    return true
end

function Client:capture(event, properties, distinct_id, options)
    if self.opted_out then return nil, "opted_out" end
    if self.paused then return nil, "paused" end
    if type(event) ~= "string" or not event:find("%S")
        or (properties ~= nil and type(properties) ~= "table") then
        return nil, "invalid_event"
    end
    if distinct_id ~= nil and (type(distinct_id) ~= "string" or #distinct_id > 200
        or not distinct_id:find("%S")) then return nil, "invalid_distinct_id" end
    if options ~= nil and type(options) ~= "table" then return nil, "invalid_options" end
    local event_time
    if options and options.timestamp ~= nil then
        event_time = normalize_timestamp(options.timestamp)
        if not event_time then return nil, "invalid_timestamp" end
    end
    distinct_id = distinct_id or self.state.id
    local valid, props = pcall(copy_properties, properties or {}, self.io.null, 0)
    if not valid then return nil, "invalid_properties" end
    for key in pairs(props) do
        if type(key) ~= "string" then return nil, "invalid_properties" end
    end
    props.distinct_id = distinct_id
    props["$lib"] = "posthog-defold"
    props["$lib_version"] = "0.4.0"
    props["$process_person_profile"] = false
    if distinct_id == self.state.id then
        for key, variant in pairs(self.applied_variants) do
            local property = "$feature/" .. key
            if props[property] == nil then props[property] = variant end
        end
    end
    local ok, encoded = pcall(self.io.encode, {
        event = event,
        uuid = self.io.uuid(),
        token = self.token,
        distinct_id = distinct_id,
        timestamp = event_time or timestamp(self.io.now()),
        properties = props,
    })
    if not ok or type(encoded) ~= "string" then return nil, "invalid_properties" end
    if #encoded > queue.max_event_bytes then return nil, "event_too_large" end
    local events = self.state.events
    if #events >= self.max_queue_size or self.queue_bytes + #encoded > queue.max_queue_bytes then
        return nil, "queue_full"
    end
    local saved, err = self:_save(self.state.id, false, queue.append(events, encoded))
    if not saved then return nil, err end
    increment(self.stats, "enqueued")
    self.queue_bytes = self.queue_bytes + #encoded
    if #events == 0 then self.flush_at_time = self.io.now() + self.flush_interval end
    return true
end

local function retryable(status)
    return status <= 0 or status == 408 or status == 429 or status >= 500
end

local function post(self, path, body, callback)
    local pending = true
    local function complete(status, response, headers, local_error)
        if not pending then return end
        pending = false
        callback(tonumber(status) or 0, response, headers, local_error)
    end
    local ok, err = pcall(self.io.post, self.host .. path, body, self.request_timeout, complete)
    if not ok then
        if not pending then error(err, 0) end
        complete(0, nil, nil, "request_failed")
    end
end

local months = {Jan=1, Feb=2, Mar=3, Apr=4, May=5, Jun=6, Jul=7, Aug=8, Sep=9, Oct=10, Nov=11, Dec=12}
local month_days = {31,28,31,30,31,30,31,31,30,31,30,31}

-- HTTP dates are UTC. os.time interprets a Lua date table in local time.
local function retry_after(headers, now)
    for key, value in pairs(headers or {}) do
        if type(key) == "string" and key:lower() == "retry-after" and type(value) == "string" then
            local seconds = value:match("^%s*(%d+)%s*$")
            if seconds then
                local delay = tonumber(seconds)
                if delay and delay < math.huge then return now + delay end
                return 0
            end
            local day, mon, year, hour, min, sec = value:match(
                "^%a%a%a, (%d%d) (%a%a%a) (%d%d%d%d) (%d%d):(%d%d):(%d%d) GMT$")
            local month = months[mon]
            if not month then return 0 end
            year, day, hour, min, sec = tonumber(year), tonumber(day), tonumber(hour), tonumber(min), tonumber(sec)
            local leap = year % 4 == 0 and (year % 100 ~= 0 or year % 400 == 0)
            local days = 365 * (year - 1970) + math.floor((year - 1) / 4)
                - math.floor((year - 1) / 100) + math.floor((year - 1) / 400) - 477
            for i = 1, month - 1 do days = days + month_days[i] end
            local limit = month_days[month]
            if leap and month == 2 then limit = limit + 1 end
            if leap and month > 2 then days = days + 1 end
            if day < 1 or day > limit or hour > 23 or min > 59 or sec > 59 then return 0 end
            return (days + day - 1) * 86400 + hour * 3600 + min * 60 + sec
        end
    end
    return 0
end

function Client:_finish_batch(request, status, headers)
    if self.batch_request ~= request then return end
    self.batch_request = nil
    if request.obsolete or self.opted_out then return end
    local now = self.io.now()
    if status <= 0 then
        increment(self.stats, "transport_error")
    elseif status >= 200 and status < 300 then
        increment(self.stats, "http_success")
    else
        increment(self.stats, "http_error")
    end
    if status == 413 and request.count > 1 then
        self.retry_count = 0
        self.batch_limit = math.floor(request.count / 2)
        return
    end
    local server_deadline = retryable(status) and retry_after(headers, now) or 0
    if not retryable(status) then
        local events = self.state.events
        local remaining = queue.remove(events, request.count)
        if self:_save(self.state.id, false, remaining) then
            local removed = 0
            for index = 1, request.count do removed = removed + #events[index] end
            self.queue_bytes = self.queue_bytes - removed
            self.retry_count, self.retry_at = 0, server_deadline
            self.batch_limit = self.max_batch_size
            self.flush_at_time = now
            return
        end
    end
    self.batch_limit = request.count
    self.retry_count = self.retry_count + 1
    self.retry_at = math.max(now + 5 * math.min(self.retry_count, 6), server_deadline)
    if self.retry_count > self.max_retries then
        self.retry_count = 0
        self.sequence_ended = true
        self.flush_at_time = now + self.flush_interval
    end
end

function Client:flush()
    if self.opted_out then return nil, "opted_out" end
    if self.paused then return nil, "paused" end
    if self.batch_request then return false, "in_flight" end
    if #self.state.events == 0 then return false, "empty" end
    local now = self.io.now()
    if now < self.retry_at then return false, "backoff" end
    local body, count = queue.batch(self.state.events, self.batch_limit,
        self.encoded_token, self.io.encode(timestamp(now)))
    local request = { count = count }
    self.sequence_ended = false
    self.batch_request = request
    increment(self.stats, "dispatches")
    increment(self.stats, "attempted_events", count)
    self.flush_at_time = now
    post(self, "/batch/", body, function(status, _, headers) self:_finish_batch(request, status, headers) end)
    return true
end

local function retryable_flags(status, body)
    if status > 0 then return status == 502 or status == 504 end
    -- Some Defold targets only expose status zero. Honor a more precise
    -- refusal reason on transports that supply it.
    local reason = type(body) == "string" and body:lower() or ""
    return not (reason:find("connection refused", 1, true) or reason:find("econnrefused", 1, true))
end

function Client:_finish_flags(request, status, body, local_error)
    if self.flag_request ~= request then return end
    local result, err
    if status >= 200 and status < 300 then
        result, err = flags.parse(self.io, body, self.flags)
    elseif not local_error and retryable_flags(status, body) and request.attempts <= self.flags_max_retries then
        request.retry_at = self.io.now() + 0.3 * 2 ^ (request.attempts - 1)
        return
    else
        err = local_error or "flags_http_" .. status
    end
    self.flag_request = nil
    if result then
        self.flags = result
        notify(self.on_flags_loaded, true)
    end
    for _, callback in ipairs(request.callbacks) do
        notify(callback, result ~= nil, err)
    end
end

function Client:_fetch_flags(request)
    request.attempts = request.attempts + 1
    request.retry_at = nil
    post(self, "/flags/?v=4", request.body, function(status, response, _, local_error)
        self:_finish_flags(request, status, response, local_error)
    end)
end

function Client:reload_flags(callback)
    assert(callback == nil or type(callback) == "function", "invalid flags callback")
    if self.opted_out then return nil, "opted_out" end
    if self.paused then return nil, "paused" end
    if self.flag_request then
        local callbacks = self.flag_request.callbacks
        if callback then callbacks[#callbacks + 1] = callback end
        return true
    end
    local request = { attempts = 0, callbacks = { callback } }
    self.flag_request = request
    local ok, body = pcall(self.io.encode, { api_key = self.token, distinct_id = self.state.id })
    if not ok or type(body) ~= "string" then
        self:_finish_flags(request, 0, nil, "flags_encode_failed")
        return true
    end
    request.body = body
    self:_fetch_flags(request)
    return true
end

function Client:get_flag(key, default)
    local entry = self.flags[key]
    if not entry or entry.value == nil then return default end
    return flags.copy(entry.value, self.io.null)
end

function Client:is_feature_enabled(key, default)
    local entry = self.flags[key]
    if entry then
        local value = entry.value
        if type(value) == "boolean" then return value end
        if type(value) == "string" then return value ~= "" end
    end
    if default == nil then return false end
    return default
end

function Client:get_variant(key, default)
    local entry = self.flags[key]
    if not entry then return default end
    if entry.variant then return entry.variant end
    return default
end

function Client:get_payload(key, default)
    local entry = self.flags[key]
    if not entry or entry.payload == nil then return default end
    return flags.copy(entry.payload, self.io.null)
end

-- Games call this only after applying the assigned variant. Reads stay silent.
function Client:expose(key, applied_variant)
    if self.opted_out then return nil, "opted_out" end
    if self.paused then return nil, "paused" end
    local entry = self.flags[key]
    if not entry or not entry.variant or entry.variant ~= applied_variant then
        return nil, "no_assignment"
    end
    local identity = self.io.encode({ key, entry.rule_id or "", applied_variant })
    local tracked = self.exposures[identity] or {}
    local response = entry.value
    if response == nil then
        response = false
    elseif type(response) ~= "boolean" and type(response) ~= "string" then
        response = true
    end
    local properties = {
        ["$feature_flag"] = key,
        ["$feature/" .. key] = applied_variant,
        ["$feature_flag_response"] = response,
        ["$feature_flag_id"] = entry.id,
        ["$feature_flag_version"] = entry.version,
        ["$feature_flag_request_id"] = entry.request_id,
        ["$feature_flag_evaluated_at"] = entry.evaluated_at,
        locally_evaluated = false,
    }
    local err
    if entry.experiment then
        properties["$feature_flag_variant_key"] = applied_variant
        properties["$feature_flag_rule_id"] = entry.rule_id
        if not tracked.exposure then
            tracked.exposure, err = self:capture("$experiment_exposure", properties)
        end
        properties["$feature_flag_config_version"] = 2
        properties["$feature_flag_reason_code"] = "experiment_split"
        properties["$feature_flag_rule_type"] = "experiment"
    end
    if not tracked.called then
        local called, called_err = self:capture("$feature_flag_called", properties)
        tracked.called, err = called, err or called_err
    end
    if not self.exposures[identity] and (tracked.called or tracked.exposure) then
        local slot = self.next_exposure_slot
        local oldest = self.exposure_slots[slot]
        if oldest then self.exposures[oldest] = nil end
        self.exposures[identity] = tracked
        self.exposure_slots[slot] = identity
        self.next_exposure_slot = slot % exposure_capacity + 1
    end
    if (entry.experiment and tracked.exposure) or (not entry.experiment and tracked.called) then
        self.applied_variants[key] = applied_variant
        return true
    end
    return nil, err
end

function Client:update()
    if self.paused or self.opted_out then return end
    local request = self.flag_request
    if request and request.retry_at and self.io.now() >= request.retry_at then
        self:_fetch_flags(request)
    end
    local count = #self.state.events
    if count > 0 and ((not self.sequence_ended and count >= self.flush_at) or self.io.now() >= self.flush_at_time) then
        self:flush()
    end
end

return Client
