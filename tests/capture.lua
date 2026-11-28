local posthog = require "posthog.posthog"
local harness = require "tests.harness"
local eq = harness.equal

local function client(options)
    local h, adapter = harness.new()
    options = options or {}
    options.project_token = "test-token"
    options.preload_flags = false
    return assert(posthog.new(options, adapter)), h, adapter, options
end

harness.run({
    { "SETUP INSTALL", function()
        local sdk, _, adapter, options = client()
        local id = sdk:distinct_id()
        assert(id:match("^00000000%-0000%-4000%-8000%-"))
        eq(assert(posthog.new(options, adapter)):distinct_id(), id)
        eq(pcall(posthog.new, {}, adapter), false)
        eq(pcall(posthog.new, { project_token = "x", flush_at = 0 }, adapter), false)
        eq(pcall(posthog.new, { project_token = "x", host = "http:///" }, adapter), false)
        eq(pcall(posthog.new, { project_token = "x", max_batch_size = math.huge }, adapter), false)
    end },
    { "CAPTURE NULLS", function()
        local sdk, h, adapter = client()
        local props = { name = "initial", missing = adapter.null, nested = { a = adapter.null },
            array = { "one", adapter.null, "three" }, distinct_id = "wrong" }
        assert(sdk:capture("started", props))
        props.name = "changed"
        local event = h:event(1)
        eq(event.event, "started")
        eq(event.distinct_id, sdk:distinct_id())
        eq(event.properties.distinct_id, sdk:distinct_id())
        eq(event.properties["$lib"], "posthog-defold")
        eq(event.properties["$process_person_profile"], false)
        eq(event.properties.name, "initial")
        eq(event.properties.missing, nil)
        eq(event.properties.nested.a, nil)
        eq(event.properties.array[2], adapter.null)
        eq(event.properties.array[3], "three")
        eq(event.timestamp, "2025-01-01T00:00:00.000Z")
        local cyclic = {}
        cyclic.ref = cyclic
        local _, err = sdk:capture("bad", cyclic)
        eq(err, "invalid_properties")
        _, err = sdk:capture("nonfinite", { number = math.huge })
        eq(err, "invalid_properties")
        _, err = sdk:capture("mixed", { values = { 1, named = 2 } })
        eq(err, "invalid_properties")
    end },
    { "CAPTURE event time override", function()
        local sdk, h = client()
        local examples = {
            {"2025-01-02T08:34:05+05:30", "2025-01-02T03:04:05Z"},
            {"2024-03-01T00:01:02.123456+01:30", "2024-02-29T22:31:02.123456Z"},
            {"2100-03-01T00:00:00+00:01", "2100-02-28T23:59:00Z"},
            {"2025-12-31t23:30:00-01:00", "2026-01-01T00:30:00Z"},
        }
        for i, pair in ipairs(examples) do
            assert(sdk:capture("historical", {original=pair[1]}, nil, {timestamp=pair[1]}))
            eq(h:event(i).timestamp, pair[2])
            eq(h:event(i).properties.original, pair[1])
        end
        for _, value in ipairs({false, "", "2025-02-29T00:00:00Z", "2025-01-01T12:00:00",
                "2025-01-01T12:00:00+03:60", "2025-01-01T12:00:00.Z", "0000-12-31T23:59:59-01:00", "9999-12-31T23:59:59-01:00"}) do
            local _, err = sdk:capture("invalid", nil, nil, {timestamp=value})
            eq(err, "invalid_timestamp")
        end
        eq(#h.disk.events, #examples)
    end },
    { "CAPTURE explicit identity and project token", function()
        local sdk, h = client()
        sdk.applied_variants.experiment = "control"
        assert(sdk:capture("external", {distinct_id="ignored"}, "visitor-17"))
        local event = h:event(1)
        eq(event.distinct_id, "visitor-17")
        eq(event.properties.distinct_id, "visitor-17")
        eq(event.token, "test-token")
        eq(event.properties["$feature/experiment"], nil)
        assert(sdk:capture("local"))
        eq(h:event(2).distinct_id, sdk:distinct_id())
        eq(h:event(2).properties["$feature/experiment"], "control")
        eq(sdk:capture("invalid", nil, false), nil)
    end },
    { "RETRY budget and server deadline", function()
        for _, header in ipairs({ "90", "Wed, 01 Jan 2025 00:01:30 GMT" }) do
            local sdk, h = client({max_retries=1})
            assert(sdk:capture("first"))
            assert(sdk:flush())
            assert(sdk:capture("later"))
            h.requests[1].reply(429, "", {["Retry-After"]=header})
            h:advance(89)
            eq(sdk:flush(), false)
            h:advance(1)
            assert(sdk:flush())
            eq(h.requests[2].body:find(h.disk.events[2], 1, true), nil)
            h.requests[2].reply(503, "", {["retry-after"]="16"})
            eq(#h.disk.events, 2)
            eq(h:event(1).event, "first")
            eq(sdk:flush(), false)
            h:advance(16)
            assert(sdk:flush())
            h.requests[3].reply(200)
            eq(h:event(1).event, "later")
            assert(sdk:flush())
            h.requests[4].reply(200)
            eq(#h.disk.events, 0)
        end
    end },
    { "BATCH", function()
        local sdk, h = client({ flush_at = 3, max_batch_size = 2 })
        for i = 1, 3 do assert(sdk:capture("event_" .. i)) end
        sdk:update()
        local first, second, third = unpack(h.disk.events)
        eq(h.requests[1].url, "https://us.i.posthog.com/batch/")
        assert(h.requests[1].body:find(first .. "," .. second, 1, true))
        eq(h.requests[1].body:find(third, 1, true), nil)
        sdk:update()
        eq(#h.requests, 1)
        h.requests[1].reply(200)
        sdk:update()
        assert(h.requests[2].body:find(third, 1, true))
        h.requests[2].reply(204)
        eq(sdk:flush(), false)
        assert(sdk:capture("timer"))
        h:advance(29)
        sdk:update()
        eq(#h.requests, 2)
        h:advance(1)
        sdk:update()
        eq(#h.requests, 3)
    end },
    { "RETRY", function()
        local sdk, h, adapter, options = client()
        assert(sdk:capture("once"))
        local original = h.disk.events[1]
        assert(sdk:flush())
        h.requests[1].reply(429)
        h:advance(4)
        eq(sdk:flush(), false)
        h:advance(1)
        sdk:update()
        assert(h.requests[2].body:find(original, 1, true))
        h.requests[2].reply(0)
        -- Simulate a fresh runtime over the same durable store.
        local reopened = assert(posthog.new(options, setmetatable({}, { __index = adapter })))
        assert(reopened:flush())
        assert(h.requests[3].body:find(original, 1, true))
        h.fail_save = true
        h.requests[3].reply(200)
        eq(h.disk.events[1], original)
        h.fail_save = false
        h:advance(5)
        reopened:update()
        assert(h.requests[4].body:find(original, 1, true))
        h.requests[4].reply(200)
        eq(#h.disk.events, 0)
    end },
    { "RETRY exhausted sequence retains FIFO until next scheduled flush", function()
        local sdk, h = client({max_retries=0, flush_at=1})
        assert(sdk:capture("first"))
        local first = h.disk.events[1]
        sdk:update()
        assert(sdk:capture("later"))
        h.requests[1].reply(503)
        h:advance(29)
        sdk:update()
        eq(#h.requests, 1)
        eq(h.disk.events[1], first)
        h:advance(1)
        sdk:update()
        assert(h.requests[2].body:find(first, 1, true))
        h.requests[2].reply(200)
        eq(h:event(1).event, "later")
    end },
    { "RETRY ignores invalid server delay", function()
        local sdk, h = client()
        assert(sdk:capture("retry"))
        assert(sdk:flush())
        h.requests[1].reply(503, "", {["retry-after"]="Sat, 31 Feb 2035 00:01:30 GMT"})
        h:advance(4)
        eq(sdk:flush(), false)
        h:advance(1)
        assert(sdk:flush())
    end },
    { "RETRY splits HTTP 413", function()
        local sdk, h = client()
        assert(sdk:capture("first"))
        assert(sdk:capture("second"))
        assert(sdk:flush())
        h.requests[1].reply(413)
        sdk:update()
        assert(h.requests[2].body:find(h.disk.events[1], 1, true))
        eq(h.requests[2].body:find(h.disk.events[2], 1, true), nil)
        h.requests[2].reply(413)
        sdk:update()
        assert(h.requests[3].body:find(h.disk.events[1], 1, true))
        h.requests[3].reply(200)
        eq(#h.disk.events, 0)
    end },
    { "CAPACITY", function()
        local sdk, h = client({ max_queue_size = 1 })
        assert(sdk:capture("retained"))
        local _, err = sdk:capture("rejected")
        eq(err, "queue_full")
        eq(h:event(1).event, "retained")
        _, err = sdk:capture("large", { large = string.rep("a", 32768) })
        eq(err, "event_too_large")
        local other, disk = client()
        for i = 1, 8 do assert(other:capture("bounded", { large = string.rep("a", 32000) })) end
        _, err = other:capture("extra", { large = string.rep("a", 32000) })
        eq(err, "queue_full")
        eq(#disk.disk.events, 8)
    end },
    { "CONSENT shared handles and stale HTTP", function()
        local h, adapter = harness.new()
        local options = { project_token = "test-token", preload_flags = false }
        adapter.storage_scope = "shared-save"
        local first = assert(posthog.new(options, adapter))
        local second = assert(posthog.new(options, setmetatable({}, { __index = adapter })))
        eq(first, second)
        assert(first:capture("before"))
        assert(second:flush())
        assert(first:opt_out())
        eq(second:capture("blocked"), nil)
        assert(second:opt_in())
        assert(second:capture("after"))
        h.requests[1].reply(200)
        eq(h:event(1).event, "after")
        assert(second:opt_out())
        eq(first:is_opted_out(), true)
        eq(#h.disk.events, 0)
    end },
    { "CONSENT", function()
        local sdk, h, adapter, options = client()
        assert(sdk:capture("cleared"))
        assert(sdk:flush())
        assert(sdk:clear_queue())
        assert(sdk:capture("new"))
        h.requests[1].reply(200)
        eq(h:event(1).event, "new")
        assert(sdk:flush())
        assert(sdk:opt_out())
        eq(#h.disk.events, 0)
        local reopened = assert(posthog.new(options, adapter))
        eq(reopened:is_opted_out(), true)
        local _, err = reopened:capture("ignored")
        eq(err, "opted_out")
        eq(reopened:distinct_id(), sdk:distinct_id())
        assert(sdk:opt_in())
        assert(sdk:capture("opted_in"))
        h.requests[2].reply(200)
        eq(h:event(1).event, "opted_in")
        h.fail_save = true
        _, err = sdk:opt_out()
        eq(err, "storage_save_failed")
        eq(sdk:is_opted_out(), true)
        assert(not sdk:capture("never_added"))
        h.fail_save = false
        assert(sdk:opt_out())
        eq(#h.disk.events, 0)
    end },
})
