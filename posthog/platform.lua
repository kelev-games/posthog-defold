local gzip = require "posthog.gzip"
local M = {}

local function uuid_from_hex(hex)
    return hex:sub(1, 8) .. "-" .. hex:sub(9, 12) .. "-4" .. hex:sub(14, 16)
        .. "-" .. string.format("%x", 8 + tonumber(hex:sub(17, 17), 16) % 4)
        .. hex:sub(18, 20) .. "-" .. hex:sub(21, 32)
end

local function random_hex()
    if html5 then
        local ok, result = pcall(html5.run, [[
            Array.from(crypto.getRandomValues(new Uint8Array(16)),
                byte => byte.toString(16).padStart(2, '0')).join('')
        ]])
        if ok and type(result) == "string" and result:match("^%x+$") and #result == 32 then
            return result
        end
    else
        local file = io.open("/dev/urandom", "rb")
        if file then
            local bytes = file:read(16)
            file:close()
            if bytes and #bytes == 16 then
                return (bytes:gsub(".", function(byte) return string.format("%02x", byte:byte()) end))
            end
        end
    end
end

local counter = 0
local function uuid()
    local hex = random_hex()
    if not hex then
        -- Defold's Lua RNG may start from a fixed seed. Mix per-process address
        -- entropy and high-resolution time without changing the game's RNG.
        counter = counter + 1
        local seed = tostring({}) .. ":" .. tostring(counter) .. ":" .. string.format("%.9f", socket.gettime())
        hex = hash_to_hex(hash(seed)) .. hash_to_hex(hash("posthog:" .. seed))
    end
    return uuid_from_hex(hex)
end

function M.new(config, host)
    local compress_batches = config.enable_compression ~= false
    local app_id = config.storage_id or sys.get_config_string("project.title", "defold")
    local scope = hash_to_hex(hash(host .. "\n" .. config.project_token))
    local path = sys.get_save_file(app_id, "posthog_" .. scope)
    return {
        storage_scope = path,
        now = socket.gettime,
        uuid = uuid,
        encode = json.encode,
        decode = function(body) return json.decode(body, { decode_null_as_userdata = true }) end,
        null = json.null,
        load = function() return sys.load(path) end,
        save = function(state) return sys.save(path, state) end,
        post = function(url, body, timeout, callback)
            local headers = { ["Content-Type"] = "application/json" }
            if compress_batches and url == host .. "/batch/" then
                body = gzip(body)
                headers["Content-Encoding"] = "gzip"
            end
            http.request(url, "POST", function(_, _, response)
                callback(response.status, response.response, response.headers)
            end, headers, body, { timeout = timeout })
        end,
    }
end

return M
