# PostHog for Defold

Capture anonymous game events and evaluate [PostHog](https://github.com/PostHog/posthog) feature flags in [Defold](https://github.com/defold/defold).
This unofficial, community-supported SDK is built by Kelev Games.

## Compatibility

- **Defold** — SDK v0.4.0 supports Defold 1.13.1 and 1.14.1. [Latest stable Defold release](https://github.com/defold/defold/releases/latest)
- **PostHog** — Works with PostHog Cloud and [self-hosted PostHog](https://github.com/PostHog/posthog-foss). Events use the legacy batch capture API (`/batch/`), and feature flags use the v4 evaluation API (`/flags/?v=4`). [PostHog capture versions](https://posthog.com/docs/libraries#sdk-versions-and-capture-v1) · [Supported features](docs/parity.md)

## Install

Open `game.project` and paste this URL under **Project → Dependencies** to follow the latest stable release:

```text
https://github.com/kelev-games/posthog-defold/releases/latest/download/posthog-defold.zip
```

Select **Project → Fetch Libraries**. The `posthog` folder will appear in Assets.
For reproducible builds, use the [v0.4.0 dependency URL](https://github.com/kelev-games/posthog-defold/releases/download/v0.4.0/posthog-defold.zip)
or choose a version from [Releases](https://github.com/kelev-games/posthog-defold/releases).

## Configure your project

Copy the **project token** from your PostHog development project's settings.
Add this section to `game.project`:

```ini
[posthog]
project_token = YOUR_PROJECT_TOKEN
host = https://us.i.posthog.com
```

Use `https://eu.i.posthog.com` for EU Cloud or your instance's HTTPS URL for self-hosted PostHog.
Keep personal API keys server-side.

## Send your first event

To try the [sample](sample), open its `game.project`, fetch libraries, and set
the token and host as above. Run the project and select **Send test event**.
Look for `tutorial_completed` in your development project’s **Activity** feed.

To send the same event from your own game, attach the following script to a
game object in the main collection. Give the object the ID `analytics` and its
script component the ID `client`.

```lua
local posthog = require "posthog.posthog"

function init(self)
    self.client = assert(posthog.new({
        project_token = sys.get_config_string("posthog.project_token"),
        host = sys.get_config_string("posthog.host"),
        opted_out = true,
        preload_flags = false,
    }))
end

function on_message(self, message_id)
    if message_id == hash("send_test_event") then
        assert(self.client:opt_in())
        assert(self.client:capture("tutorial_completed"))
        self.client:flush()
        self.sending = true
    end
end

function update(self)
    if self.sending then self.client:update() end
end
```

After granting measurement consent in the test game, trigger the example from another script:

```lua
msg.post("/analytics#client", "send_test_event")
```

Keep the game running and look for `tutorial_completed` in your PostHog project's
**Activity** feed. A successful `capture()` queues the event locally. Seeing it in
PostHog confirms delivery.

For a shipping game, connect the client to your saved consent preference and
handle revocation and storage failures. [Game integration guide](docs/game-integration.md)

## Data and consent

On a fresh installation the defaults enable capture and immediately request flags.
Set `opted_out = true` for consent-first setup. Setting `preload_flags = false`
suppresses the startup flag request while allowing capture when opted in.

| Destination | Data |
| --- | --- |
| Game save storage | Installation UUID, consent choice and queued event contents. The save scope uses storage ID, normalized host and project token. A new scope starts with its own queue, identity and consent defaults. A previously used scope restores its saved state. |
| Flags endpoint | Project token and installation UUID. Flag results and applied variants stay in memory. |
| Batch endpoint | Project token, event name, UUID, timestamp, distinct ID, SDK name and version, game-supplied properties and applicable experiment variants. Person profile processing is disabled on captured events. |

The SDK does not add an IP field by default. The receiving host or reverse proxy
sees the network connection. IP forwarding, logging and GeoIP enrichment depend
on the deployment. Choose game-supplied properties with their storage and
delivery in mind. Opt-out stops new requests immediately. A successful save
clears the queue and preserves the choice across restarts. An in-flight request
can still arrive. If saving fails, the previous on-disk consent can return on
the next launch.

## API

This reference describes SDK v0.4.0 plus the unreleased extensions below.

| Method | Behavior |
| --- | --- |
| `posthog.new(config)` | Creates a client. Invalid configuration raises an error. Storage failures return `nil, error_code`. |
| `client:distinct_id()` | Returns the anonymous installation UUID. |
| `client:capture(event, properties?, distinct_id?, options?)` | Adds an event to the durable FIFO. Returns `true` when accepted locally, or `nil, error_code`. |
| `client:update()` | Drives batch delivery and scheduled retries. Call from a Defold script's `update`. |
| `client:flush()` | Starts a batch immediately when eligible. It returns `true` when a request starts, `false, reason` when deferred or empty, and `nil, "opted_out"` when disabled. |
| `client:clear_queue()` | Clears queued capture and current experiment tracking. |
| `client:opt_out()` | Stops new capture and flag requests, clears queued capture, and saves consent. A request already sent can still reach PostHog. |
| `client:opt_in()` | Saves consent and enables capture. Call `reload_flags()` to resume evaluation. |
| `client:is_opted_out()` | Returns the current consent state. |
| `client:reload_flags(callback?)` | Returns `true` when accepted. Concurrent reloads share one request. The callback receives `(success, error_code)`. While opted out it returns `nil, "opted_out"` immediately and skips the callback. |
| `client:get_flag(key, default?)` | Reads the cached flag value, including explicit `false`. |
| `client:is_feature_enabled(key, default?)` | Reads a boolean or treats a nonempty string as enabled. For absent flags and other value types, it uses the caller default, which defaults to `false`. |
| `client:get_variant(key, default?)` | Reads an assigned experiment variant key or a legacy multivariate string. |
| `client:get_payload(key, default?)` | Reads a decoded legacy payload. Typed v4 values are available through `get_flag`. |
| `client:expose(key, applied_variant)` | Records the current assignment after the game applies it. Returns `nil, "no_assignment"` when the variant cannot be confirmed. Repeated applications are deduplicated while the assignment is in the exposure history. |

`opt_out()`, `opt_in()`, and `clear_queue()` return `true` on success and
`nil, "storage_save_failed"` when they cannot persist a change. If saving
opt-out fails, the client still stops sending for the rest of that instance.
Observe return values for any operation the game needs to guarantee.

### Temporary eligibility checks (unreleased)

If a game must recheck eligibility at launch, pass `paused = true` to
`posthog.new` on **each launch**. This blocks automatic flag preload even
when saved consent allows collection. The default is false. A second call
for a live save scope returns the existing client with its original options.
Use `client:pause()` before starting a refresh on a live client.

| Method | Behavior |
| --- | --- |
| `client:pause()` | Returns `true`. Stops new capture and requests without writing consent or erasing the queue. |
| `client:resume(expected_distinct_id)` | Returns `true` for the same SDK installation with consent. Returns `nil, "opted_out"` or `nil, "installation_mismatch"` on refusal. |

While paused, `capture`, `expose`, `flush` and `reload_flags` return
`nil, "paused"`. Opt-out takes precedence. Cached flag reads remain local.
Pending flag callbacks receive `false, "paused"` and later responses are
ignored. An already dispatched batch can still complete and update the queue.
Resuming leaves retry deadlines intact. Call `update()` or `flush()` to
deliver and `reload_flags()` for a fresh evaluation.

The game must check that the decision is current and that its own installation
still owns the queue. Pass the SDK UUID saved before the check to `resume`.
A game installation ID stored in event properties is outside the SDK’s control.
Keep the client paused while a decision is missing. For a denial, withdrawal,
or change of installation, call `opt_out()` and verify deletion before reuse.
`opt_in()` alone never lifts a pause. See the [integration guide](docs/game-integration.md).

### Delivery diagnostics (unreleased)

`client:delivery_stats()` returns a fresh table of local counts for event
delivery. It includes no event data, identifiers, URLs, or response bodies.
Nothing is logged or persisted. Flag requests are excluded.

| Fields | Meaning |
| --- | --- |
| `queue_depth`, `in_flight` | Events currently queued (including pending acknowledgments) and events in the active batch. |
| `enqueued` | Events saved by this client, excluding restored events. |
| `dispatches`, `attempted_events` | Batch attempts and total events attempted, including retries. |
| `http_success`, `http_error`, `transport_error` | Batch completions with HTTP 2xx, other positive status, or no HTTP status. Obsolete completions are ignored. |
| `save_failures` | Failed SDK state writes, including consent changes. |

Counters saturate at 65,535 and reset on client creation or at the start
of `opt_out()`. An HTTP success can coincide with a failed local save.
Check the destination separately to confirm ingestion.

### Flag callbacks and configuration

Handle immediate refusal as well as completion when a game waits for flags:

```lua
local function flags_ready(success, reason)
    if success then
        -- Read the cached value and apply the selected game variant.
    else
        print("Using game defaults", reason)
    end
end
local accepted, reason = analytics:reload_flags(flags_ready)
if not accepted then flags_ready(false, reason) end
```

Config options include `host` (US ingestion by default), `storage_id`
(project title by default), `preload_flags` (true), `on_flags_loaded`
(optional callback), `flags_max_retries` (one), and `request_timeout` (10
seconds). Use a stable `storage_id` to keep the UUID and queue across game name
changes. Data is scoped by that ID, the normalized host, and the project token.

Experiment exposure history retains the last 256 distinct flag, rule and
variant combinations in insertion order. An evicted assignment can emit a
new exposure when applied again. Metric attribution retains the most recently
applied variant for each flag independently of this history. Use
stable flag keys in long-running games. A successful `clear_queue()` clears
queued events, exposure history and applied variants. Opt-out immediately
clears the in-memory experiment state. Clearing the persisted queue requires
the opt-out save to succeed.

The queue defaults to 1,000 events, `flush_at = 20`, `flush_interval = 30`
seconds, and `max_batch_size = 50`. It also limits events to 32 KiB, batches to
64 KiB, and the queue to 256 KiB. A full queue rejects new events. Retryable
HTTP and network failures keep the original event UUID and timestamp. Permanent
HTTP failures discard the rejected batch. HTTP 413 splits batches, and a single
event that still fails the size check is discarded.

Capture uses the installation UUID by default. Pass a nonblank string of up to
200 bytes as the third argument to assign one event to another distinct ID.
The stored installation ID and flag evaluation keep using the installation UUID.
Only events for that UUID inherit its applied experiment variants. Each newly
captured event carries the project token as well as the batch envelope.
Person profile creation stays disabled.

Pass an RFC 3339 event time in the fourth argument to capture a previously
observed event. Use a four-digit year (0001–9999), seconds (00–59), and a
`Z` or numeric offset. The SDK preserves fractional seconds, converts the
instant to UTC, and returns `nil, "invalid_timestamp"` for an invalid value.
Omitting the option uses the SDK clock. The event retains its time on retry.

```lua
analytics:capture("race_finished", { place = 2 }, nil, {
    timestamp = "2025-01-02T08:34:05+05:30",
})
```

SDK v0.4.0 gzips capture batches by default. Set
`enable_compression = false` for a receiver that requires plain JSON.
v0.3.0 defaults to uncompressed batches. Flags use ordinary JSON. Queue and batch limits
apply to the uncompressed data. A reverse proxy must accept gzip request
bodies and forward their `Content-Encoding` header. For HTML5, allow
`Content-Encoding` and `Content-Type` in CORS preflight responses.

Capture retries continue by default. To limit retries in one delivery sequence, set `max_retries` to an integer from 0 to 1000. A value of 3 allows
the initial request and three retries. Once that budget is exhausted, the
client retains the batch at the head of the durable queue. An explicit flush
can start a new sequence after cooldown. Automatic delivery resumes at the
next flush interval after cooldown has elapsed. The backoff starts
at five seconds and increases by five seconds up to 30. A longer valid
`Retry-After` delay (seconds or a GMT HTTP date) takes precedence. HTML5
proxies should expose `Retry-After` to cross-origin clients using
`Access-Control-Expose-Headers`.

The SDK keeps
flags and applied variants in memory and persists the installation UUID,
consent, and capture queue. The platform adapter uses system randomness when
available and a process-local fallback for analytics identifiers. Browser
storage lifetime is subject to browser settings. Identify, alias, groups,
reset, lifecycle events, autocapture, error tracking, and replay are tracked
in the [parity matrix](docs/parity.md).

## Agent skills

For help integrating the SDK in a game, copy the
[integration skill](.agents/skills/integrate-posthog-defold) folder into the
game repository’s `.agents/skills/` directory. In Codex, invoke
`$integrate-posthog-defold`. Agents working in this SDK checkout can use
`$contribute-posthog-defold`. [Repository instructions](AGENTS.md)

## Development

Use the full Java JDK for Android bundling. Use the versions in
[tools/toolchain.json](tools/toolchain.json) and
[`.python-version`](.python-version). Lua and Python tooling have no package
dependencies. Run these commands from the repository root.

```sh
lua tests/capture.lua
lua tests/flags.lua
lua tests/exposure.lua
lua tests/public_api.lua
uv run --no-project tools/parity.py check
uv run --no-project tools/parity.py next --milestone v0.2
uv run --no-project tools/library_zip.py HEAD dist/posthog-defold.zip
uv run --no-project tools/wire_test.py dist/posthog-defold.zip \
  --platform macos --bob /path/to/bob.jar --java /path/to/java
```

For setup issues, see [troubleshooting](docs/troubleshooting.md). For SDK bugs
and feature requests, see the [contributor guide](CONTRIBUTING.md).

The [upstream compliance harness](docs/upstream-compliance.md) runs the pinned
PostHog client contracts against a packaged Defold game.

The wire test serves the ZIP and mock PostHog endpoints on loopback. It copies
the sample to a temporary project, resolves the ZIP using Bob, and checks
requests from the running bundle. For `html5`, provide `--chrome` with a Chrome
or Chromium executable. For `ios-simulator`, boot an Apple Silicon simulator.
For `android`, start an ARM64 emulator and make `adb` available. The runner
installs a temporary sample package and removes it when the test ends.
Use `--defold-version 1.13.1` with the matching Bob JAR to check that engine release.

Build a release asset from the release tag with
`TZ=UTC uv run --no-project tools/library_zip.py v0.4.0 dist/posthog-defold.zip`.
The release ZIP has SHA-256 `9c4ae528c346f57d211f4217b9a36fd67d25ab95f478b0d09b5a9ea9d47b143f`.
Use the same ZIP for consuming projects and the sample.
See [maintaining parity](docs/maintaining-parity.md) for reference updates.
