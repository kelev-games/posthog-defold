local posthog = require "posthog.posthog"
local harness = require "tests.harness"
local eq = harness.equal

local rule_id = "3f6b1c2e-7a4d-4b8e-9c21-5d0e8f7a6b13"
local request_id = "7c0e5d1a-3b2f-4e6d-8a9c-0f1e2d3c4b5d"

local function assignment(value, variant, rule)
    return { value = value, reason = { code = "experiment_split" },
        metadata = { id = 412, version = 9, config_version = 2, rule_type = "experiment",
            rule_id = rule or rule_id, variant_key = variant } }
end

local function client(options)
    local h, adapter = harness.new()
    options = options or {}
    options.project_token = "test-token"
    options.preload_flags = false
    local sdk = assert(posthog.new(options, adapter))
    function h:load(flags)
        assert(sdk:reload_flags())
        self.requests[#self.requests].reply(200, self:response({
            flags = flags, requestId = request_id, evaluatedAt = 1735689600000,
        }))
    end
    return sdk, h, adapter
end

harness.run({
    { "EXPOSURE EXPOSURE-FALSE", function()
        local sdk, h = client()
        h:load({ experiment = assignment(false, "control") })
        eq(sdk:get_flag("experiment", true), false)
        eq(sdk:is_feature_enabled("experiment", true), false)
        eq(sdk:get_variant("experiment", "fallback"), "control")
        eq(#h.disk.events, 0)
        assert(sdk:expose("experiment", "control"))
        local event, called = h:event(1), h:event(2)
        eq(event.distinct_id, sdk:distinct_id())
        eq(event.event, "$experiment_exposure")
        eq(event.properties["$feature_flag"], "experiment")
        eq(event.properties["$feature_flag_variant_key"], "control")
        eq(event.properties["$feature_flag_response"], false)
        eq(event.properties["$feature_flag_rule_id"], rule_id)
        eq(event.properties["$feature_flag_request_id"], request_id)
        eq(event.properties["$feature_flag_id"], 412)
        eq(event.properties["$feature_flag_version"], 9)
        eq(event.properties["$feature_flag_evaluated_at"], 1735689600000)
        eq(event.properties.locally_evaluated, false)
        eq(event.properties["$feature_flag_config_version"], nil)
        eq(called.event, "$feature_flag_called")
        eq(called.properties["$feature_flag_config_version"], 2)
        assert(called.uuid ~= event.uuid)
        assert(sdk:capture("metric"))
        eq(h:event(3).properties["$feature/experiment"], "control")
    end },
    { "EXPOSURE-DEDUPE", function()
        local sdk, h = client()
        h:load({ experiment = assignment(true, "control") })
        assert(sdk:expose("experiment", "control"))
        h:load({ experiment = assignment(true, "control") })
        assert(sdk:expose("experiment", "control"))
        eq(#h.disk.events, 2)
        h:load({ experiment = assignment(true, "test") })
        assert(sdk:capture("before_change"))
        eq(h:event(3).properties["$feature/experiment"], "control")
        assert(sdk:expose("experiment", "test"))
        assert(sdk:capture("after_change"))
        eq(h:event(6).properties["$feature/experiment"], "test")
        h:load({ experiment = assignment(true, "test", "8e2d4a61-0b5c-4f3a-a7d9-1c6e2b9f4d70") })
        assert(sdk:expose("experiment", "test"))
        eq(#h.disk.events, 8)
    end },
    { "EXPOSURE incremental eviction", function()
        local sdk, h = client()
        for i = 1, 257 do
            local variant = "v" .. i
            h:load({game = assignment(false, variant)})
            assert(sdk:expose("game", variant))
            assert(sdk:flush())
            h.requests[#h.requests].reply(200)
        end
        h:load({game = assignment(false, "v2")})
        assert(sdk:expose("game", "v2"))
        eq(#h.disk.events, 0)
        h:load({game = assignment(false, "v1")})
        assert(sdk:expose("game", "v1"))
        eq(#h.disk.events, 2)
        assert(sdk:clear_queue())
        assert(sdk:expose("game", "v1"))
        eq(#h.disk.events, 2)
    end },
    { "EXPOSURE-GUARDS", function()
        local sdk, h, adapter = client()
        local incomplete = assignment("test", "test")
        incomplete.metadata.rule_id = nil
        local bad_rule = assignment(true, "test", "broken-rule")
        local holdout = assignment(false, "test")
        holdout.reason.code = "holdout"
        local forced = assignment("test", "test")
        forced.reason.code = "forced_variant"
        h:load({ incomplete = incomplete, bad_rule = bad_rule, holdout = holdout, forced = forced, plain = { value = false },
            failed = { failed = true, value = adapter.null }, real = assignment(true, "control") })
        for _, key in ipairs({ "incomplete", "bad_rule", "holdout", "forced", "missing", "plain", "failed", "real" }) do
            local _, err = sdk:expose(key, "test")
            eq(err, "no_assignment")
        end
        eq(#h.disk.events, 0)
        assert(sdk:opt_out())
        eq(sdk:get_variant("real"), nil)
        local _, err = sdk:expose("real", "control")
        eq(err, "opted_out")
    end },
    { "EXPOSURE diagnostic rendering", function()
        local sdk, h, adapter = client()
        h:load({ amount = assignment(25, "boosted"), empty = assignment(adapter.null, "empty") })
        eq(sdk:get_flag("amount"), 25)
        eq(sdk:get_flag("empty", "fallback"), "fallback")
        assert(sdk:expose("amount", "boosted"))
        assert(sdk:expose("empty", "empty"))
        eq(h:event(1).properties["$feature_flag_response"], true)
        eq(h:event(3).properties["$feature_flag_response"], false)
    end },
    { "EXPOSURE legacy and rejection", function()
        local sdk, h = client({ max_queue_size = 1 })
        h:load({ legacy = { variant = "blue" } })
        assert(sdk:capture("filler"))
        local _, err = sdk:expose("legacy", "blue")
        eq(err, "queue_full")
        assert(sdk:flush())
        h.requests[#h.requests].reply(200)
        assert(sdk:expose("legacy", "blue"))
        assert(sdk:expose("legacy", "blue"))
        eq(h:event(1).event, "$feature_flag_called")
        eq(h:event(1).properties["$feature_flag_response"], "blue")
        eq(#h.disk.events, 1)
        assert(sdk:clear_queue())
        assert(sdk:capture("metric"))
        eq(h:event(1).properties["$feature/legacy"], nil)
    end },
})
