local M = {}

function M.new()
    local h = { time = 1735689600, disk = {}, requests = {}, encoded = {}, decoded = {}, ids = 0 }
    local adapter = {}
    local null = {}
    adapter.null = null

    local function clone(value)
        if type(value) ~= "table" or value == null then return value end
        local result = {}
        for key, child in pairs(value) do result[key] = clone(child) end
        return result
    end

    local function encode(value)
        if value == null then return "null" end
        local kind = type(value)
        if kind == "string" then
            return '"' .. value:gsub('[%z\1-\31\\"]', function(char)
                if char == '"' or char == '\\' then return '\\' .. char end
                return string.format("\\u%04x", char:byte())
            end) .. '"'
        end
        if kind == "number" or kind == "boolean" then return tostring(value) end
        assert(kind == "table")
        local items = {}
        if #value > 0 then
            for i = 1, #value do items[i] = encode(value[i]) end
            return "[" .. table.concat(items, ",") .. "]"
        end
        for key, child in pairs(value) do
            assert(type(key) == "string")
            items[#items + 1] = encode(key) .. ":" .. encode(child)
        end
        table.sort(items)
        return "{" .. table.concat(items, ",") .. "}"
    end

    adapter.now = function() return h.time end
    adapter.uuid = function()
        h.ids = h.ids + 1
        return string.format("00000000-0000-4000-8000-%012d", h.ids)
    end
    adapter.encode = function(value)
        local wire = encode(value)
        h.encoded[wire] = clone(value)
        return wire
    end
    adapter.decode = function(wire)
        local value = h.decoded[wire]
        assert(value ~= nil, "unregistered response")
        return clone(value)
    end
    adapter.load = function() return clone(h.disk) end
    adapter.save = function(value)
        if h.fail_save then return false end
        h.disk = clone(value)
        return true
    end
    adapter.post = function(url, body, timeout, reply)
        h.requests[#h.requests + 1] = { url = url, body = body, timeout = timeout, reply = reply }
    end

    function h:response(value)
        local wire = adapter.encode(value)
        self.decoded[wire] = clone(value)
        return wire
    end

    function h:event(index)
        return self.encoded[self.disk.events[index]]
    end

    function h:advance(seconds)
        self.time = self.time + seconds
    end

    return h, adapter
end

function M.equal(actual, expected)
    assert(actual == expected, ("expected %s, got %s"):format(tostring(expected), tostring(actual)))
end

function M.run(cases)
    local first = true
    for _, entry in ipairs(cases) do
        local ok, err = xpcall(entry[2], debug.traceback)
        if ok then
            print("PASS " .. entry[1])
        else
            first = false
            io.stderr:write("FAIL " .. entry[1] .. "\n" .. err .. "\n")
        end
    end
    if not first then os.exit(1) end
end

return M
