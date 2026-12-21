local posthog = require "posthog.posthog"
local harness = require "tests.harness"

-- Capture callable public names, including inherited methods on a client.
local function public_functions(object)
    local names = {}
    for name, value in pairs(object) do
        if type(value) == "function" and name:sub(1, 1) ~= "_" then
            names[#names + 1] = name
        end
    end
    table.sort(names)
    return table.concat(names, " ")
end

local _, adapter = harness.new()
local client = assert(posthog.new({ project_token = "test", preload_flags = false }, adapter))
harness.equal(public_functions(posthog), "new")
harness.equal(public_functions(getmetatable(client).__index), table.concat({
    "capture", "clear_queue", "delivery_stats", "distinct_id", "expose", "flush", "get_flag", "get_payload",
    "get_variant", "is_feature_enabled", "is_opted_out", "new", "opt_in", "opt_out",
    "pause", "reload_flags", "resume", "update",
}, " "))
print("PASS public API snapshot")
