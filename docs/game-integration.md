# Integrating analytics with game consent

Require `posthog.posthog` in the script that owns the client. Initialize one
client per save scope. Repeated initialization in the same Lua state returns the
live client with its original options. Route SDK calls from other Lua states
through the owning script. Call `update()` from that script. To gate analytics
on consent, create new installations with `opted_out = true`. Existing
installations restore the consent saved by `opt_out()` or `opt_in()`.

```lua
local posthog = require "posthog.posthog"

function init(self)
    self.measurement_enabled = false
    local ok, client, reason = pcall(posthog.new, {
        project_token = sys.get_config_string("posthog.project_token"),
        host = sys.get_config_string("posthog.host"),
        opted_out = true,
        preload_flags = false,
    })
    if ok and client then
        self.analytics = client
    else
        print("Analytics unavailable", ok and reason or "invalid initialization")
    end
end

function update(self)
    if self.measurement_enabled then self.analytics:update() end
end

function on_message(self, message_id, message, sender)
    local analytics = self.analytics
    if not analytics then
        if message_id == hash("analytics_consent_granted") or message_id == hash("analytics_consent_revoked") then
            msg.post(sender, "analytics_consent_result", { saved = false, reason = "analytics_unavailable" })
        end
        return
    end
    if message_id == hash("analytics_consent_granted") then
        local saved, reason = analytics:opt_in()
        self.measurement_enabled = saved == true
        if saved then analytics:reload_flags() end
        msg.post(sender, "analytics_consent_result", { saved = saved == true, reason = reason })
    elseif message_id == hash("analytics_consent_revoked") then
        self.measurement_enabled = false
        local saved, reason = analytics:opt_out()
        msg.post(sender, "analytics_consent_result", { saved = saved == true, reason = reason })
    elseif message_id == hash("tutorial_completed") and self.measurement_enabled then
        local accepted, reason = analytics:capture("tutorial_completed")
        if not accepted and reason ~= "opted_out" then print(reason) end
    end
end
```

### Refreshing an existing decision (unreleased)

When eligibility expires, pause before the next update or event. At cold
launch, use `paused = true` in the initial configuration. The game must
associate queued data with its own installation across restarts. Treat an
unknown or changed owner as ineligible and complete the revocation path
before enabling a new installation.

```lua
-- At the start of a refresh
analytics:pause()
local expected_id = analytics:distinct_id()

-- Call only for the current request after verifying game installation
-- ownership, saved consent and an affirmative policy decision.
local function on_approved()
    local resumed, reason = analytics:resume(expected_id)
    if not resumed then return nil, reason end
    analytics:flush() -- Give short sessions a chance to send immediately.
    analytics:reload_flags()
    return true
end
```

Ignore superseded callbacks. Keep the pause on timeout and discard events
that occur before approval. If consent was previously withdrawn, save a
new explicit grant with `opt_in()` before resuming. An eligibility refresh
alone cannot grant consent.

### Game configuration and recovery

Set `project_token` under `[posthog]` in your game's `game.project`.
On each launch, restore the game’s saved measurement preference and send
`analytics_consent_granted` or `analytics_consent_revoked` to the owning
script. Send the same messages when the player changes the preference. Treat
a missing or unreadable preference as measurement off.
On `analytics_consent_result`, confirm a saved choice only when `saved` is true.
Persist a revocation in the game’s preference before asking the SDK to save it.
If the SDK write fails, continue blocking measurement and retry `opt_out()`.
On restart, replay the saved revocation before permitting updates or capture.
Disabling flag preloading prevents a request during this recovery.
Send `tutorial_completed` when the player completes the tutorial. To verify
delivery, look for that event and installation ID in your development project.
For experiments, retrieve the cached variant, apply it in the game, and then
call `analytics:expose(key, variant)`. Pass an explicit
default to a flag accessor when the game has a fallback. Keep flag keys, layout
behavior, and event names in the game. Use the PostHog **project token** from
client setup. Keep personal API keys server-side. For EU use
`https://eu.i.posthog.com`. Custom analytics domains should use HTTPS and
permit cross-origin JSON POSTs from the game's HTML5 origin.
