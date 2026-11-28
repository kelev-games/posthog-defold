local M = {}

-- Defold limits serialized save tables to 512 KiB, including table overhead.
M.max_queue_bytes = 256 * 1024
M.max_event_bytes = 32 * 1024
local max_batch_bytes = 64 * 1024

local function copy(events, first)
    local result = {}
    for index = first, #events do
        result[#result + 1] = events[index]
    end
    return result
end

function M.valid(events)
    if type(events) ~= "table" or #events > 1000 then return false end
    local bytes = 0
    for index = 1, #events do
        local event = events[index]
        if type(event) ~= "string" or #event > M.max_event_bytes then return false end
        bytes = bytes + #event
    end
    return bytes <= M.max_queue_bytes, bytes
end

function M.append(events, event)
    local next_events = copy(events, 1)
    next_events[#next_events + 1] = event
    return next_events
end

function M.remove(events, count)
    return copy(events, count + 1)
end

function M.batch(events, max_count, token, timestamp)
    local prefix = '{"api_key":' .. token .. ',"sent_at":' .. timestamp .. ',"batch":['
    local count, bytes = 0, #prefix + 2
    while count < math.min(#events, max_count) do
        local size = #events[count + 1] + 1
        if bytes + size > max_batch_bytes then break end
        count = count + 1
        bytes = bytes + size
    end
    return prefix .. table.concat(events, ",", 1, count) .. "]}", count
end

return M
