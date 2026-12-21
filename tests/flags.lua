local posthog = require "posthog.posthog"
local harness = require "tests.harness"
local eq = harness.equal

local function client(options)
    local h, adapter = harness.new()
    options = options or {}
    options.project_token = "test-token"
    return assert(posthog.new(options, adapter)), h, adapter
end

harness.run({
    { "PAUSE cancels flag retries and ignores stale responses", function()
        local sdk, h = client({paused = true})
        local id = sdk:distinct_id()
        eq(#h.requests, 0)
        local _, err = sdk:reload_flags()
        eq(err, "paused")
        assert(sdk:resume(id))
        local calls, reason = 0
        local function complete(ok, failure)
            calls, reason = calls + 1, failure
        end
        assert(sdk:reload_flags(complete))
        assert(sdk:reload_flags(complete))
        assert(sdk:pause())
        eq(calls, 2)
        eq(reason, "paused")
        assert(sdk:resume(id))
        assert(sdk:reload_flags(complete))
        h.requests[1].reply(200, h:response({flags = {stale = {enabled = true}}}))
        eq(sdk:get_flag("stale"), nil)
        h.requests[2].reply(502)
        assert(sdk:pause())
        h:advance(60)
        sdk:update()
        assert(sdk:resume(id))
        sdk:update()
        eq(#h.requests, 2)
        eq(calls, 3)
        eq(reason, "paused")
    end },
    { "FLAGS-HTTP FLAGS-CACHE", function()
        local loaded = 0
        local sdk, h, adapter = client({ on_flags_loaded = function() loaded = loaded + 1 end })
        local called = 0
        assert(sdk:reload_flags(function(ok) eq(ok, true); called = called + 1 end))
        eq(#h.requests, 1)
        eq(h.requests[1].url, "https://us.i.posthog.com/flags/?v=4")
        eq(h.encoded[h.requests[1].body].api_key, "test-token")
        eq(h.encoded[h.requests[1].body].distinct_id, sdk:distinct_id())
        h.requests[1].reply(502)
        sdk:update()
        eq(#h.requests, 1)
        h:advance(0.29)
        sdk:update()
        eq(#h.requests, 1)
        h:advance(0.02)
        sdk:update()
        h.requests[2].reply(200, h:response({ flags = { first = { enabled = true } } }))
        eq(called, 1)
        eq(loaded, 1)
        eq(sdk:get_flag("first"), true)
        eq(#h.requests, 2)
        assert(sdk:reload_flags(function(ok, err) eq(ok, false); eq(err, "flags_http_400"); called = called + 1 end))
        h.requests[3].reply(400)
        eq(called, 2)
        eq(sdk:get_flag("first"), true)
        assert(sdk:reload_flags())
        h.requests[4].reply(200, h:response({ errorsWhileComputingFlags = true,
            flags = { second = { value = false }, failed = { value = adapter.null, failed = true } } }))
        eq(sdk:get_flag("first"), true)
        eq(sdk:get_flag("second"), false)
        eq(sdk:get_flag("failed", "default"), "default")
        assert(sdk:reload_flags())
        h.requests[5].reply(200, h:response({ flags = {}, quotaLimited = { "feature_flags" } }))
        eq(sdk:get_flag("first"), true)
        assert(sdk:reload_flags())
        h.requests[6].reply(200, h:response({ flags = {} }))
        eq(sdk:get_flag("first"), nil)
    end },
    { "FLAGS endpoint-specific retries", function()
        for _, status in ipairs({408, 429, 500, 501, 503, 505}) do
            local sdk, h = client()
            h.requests[1].reply(status)
            h:advance(1)
            sdk:update()
            eq(#h.requests, 1)
        end
        for _, status in ipairs({0, 502, 504}) do
            local sdk, h = client()
            h.requests[1].reply(status)
            h:advance(1)
            sdk:update()
            eq(#h.requests, 2)
            eq(h.requests[2].body, h.requests[1].body)
            h.requests[2].reply(status)
            h:advance(1)
            sdk:update()
            eq(#h.requests, 2)
        end
        local sdk, h, adapter = client()
        h.requests[1].reply(0, "ECONNREFUSED")
        h:advance(1)
        sdk:update()
        eq(#h.requests, 1)
        local failure
        adapter.post = function() error("invalid request") end
        sdk:reload_flags(function(_, err) failure = err end)
        eq(failure, "request_failed")
        adapter.encode = function() error("invalid input") end
        sdk:reload_flags(function(_, err) failure = err end)
        eq(failure, "flags_encode_failed")
    end },
    { "FLAGS-VALUE FLAGS-PAYLOAD", function()
        local sdk, h, adapter = client()
        local false_payload = h:response(false)
        local string_payload = h:response("false")
        h.requests[1].reply(200, h:response({
            featureFlags = { off = false, on = true, variant = "blue", malformed = true, null_value = true },
            featureFlagPayloads = { off = false_payload, on = string_payload,
                variant = { size = 3, enabled = false }, malformed = "broken", null_value = adapter.null },
        }))
        eq(sdk:get_flag("off", true), false)
        eq(sdk:is_feature_enabled("off", true), false)
        eq(sdk:is_feature_enabled("missing", true), true)
        eq(sdk:is_feature_enabled("missing"), false)
        eq(sdk:get_flag("variant", "default"), "blue")
        eq(sdk:is_feature_enabled("variant"), true)
        eq(sdk:get_variant("off", "default"), "default")
        eq(sdk:get_variant("variant", "default"), "blue")
        eq(sdk:get_payload("off", true), false)
        eq(sdk:get_payload("on", true), "false")
        eq(sdk:get_payload("malformed", false), false)
        eq(sdk:get_payload("null_value", "default"), "default")
        eq(sdk:get_payload("missing", "default"), "default")
        local payload = sdk:get_payload("variant")
        eq(payload.enabled, false)
        payload.size = 10
        eq(sdk:get_payload("variant").size, 3)
        eq(#h.disk.events, 0)
        eq(#h.requests, 1)
    end },
    { "CONSENT cancels pending flags", function()
        local sdk, h, adapter = client()
        local cancelled = 0
        assert(sdk:reload_flags(function(ok, err)
            eq(ok, false)
            eq(err, "opted_out")
            cancelled = cancelled + 1
        end))
        assert(sdk:opt_out())
        eq(cancelled, 1)
        eq(sdk:reload_flags(), nil)
        assert(posthog.new({ project_token = "test-token" }, adapter))
        eq(#h.requests, 1)
        assert(sdk:opt_in())
        assert(sdk:reload_flags())
        h.requests[2].reply(200, h:response({ flags = { color = { value = "green" } } }))
        h.requests[1].reply(200, h:response({ flags = { color = { value = "stale" } } }))
        eq(sdk:get_flag("color"), "green")
    end },
})
