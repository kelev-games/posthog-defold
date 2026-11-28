# Troubleshooting the community SDK

| Symptom | What to check |
| --- | --- |
| Defold cannot require the module | Fetch Libraries, confirm that the dependency URL serves the versioned ZIP, and use `require "posthog.posthog"`. The library shares the `posthog` directory. |
| Capture succeeds but the event is missing | Success means the event entered the local queue. Ensure the owning script calls `update()`, check consent and the project's ingestion host, then call `flush()`. On HTML5, inspect the POST and CORS preflight in browser developer tools. Confirm the event in the intended PostHog project. |
| Flush reports `in_flight` or `backoff` | Keep calling `update()` while the client waits for an HTTP response or a retry. `empty` means there are no queued events to send. |
| Capture reports `queue_full` or `event_too_large` | Check connectivity and reduce event volume or property size. The README lists count and byte limits. |
| Initialization reports a storage error | Check write access and available space in the game's save location. Keep the storage ID, token, and host consistent across launches. Deleting the save file also deletes the saved consent decision, anonymous ID, and pending events. |
| A flag always returns the fallback | After opting in, call `reload_flags()` and inspect its callback. Confirm the flag key, region, project, and targeting for this anonymous installation. A successful response can contain zero assignments. An explicit false is a valid result. |
| Exposure reports `no_assignment` | Call `expose` with the current variant only after the game applies it. A fallback, stale variant, or incomplete experiment record cannot establish an assignment. |

For help, open an issue in the Kelev Games Defold SDK repository with a minimal
reproduction and sanitized observations. [Contribution guide](../CONTRIBUTING.md)

## Headless Defold reports flags_http_0

The stock Defold 1.14.1 headless engine omits the Lua HTTP extension. In that
engine, `http` is nil and the SDK cannot send flags or batches. Check
`type(http) == "table" and type(http.request) == "function"` in the running
game. For wire tests on a machine without a GPU, run the standard engine with
software rendering. [Defold 1.14.1 engine targets](https://github.com/defold/defold/blob/ee283d4dad9fa451dd6399d83602e1dc25133681/engine/engine/CMakeLists.txt#L555-L570)

## Installing from a private release

If Defold cannot download a private release, use an authenticated GitHub CLI and Python 3
to download the ZIP and serve it from a fresh temporary directory.

```sh
sdk_dir=$(mktemp -d) &&
  gh release download --repo kelev-games/posthog-defold --pattern posthog-defold.zip --dir "$sdk_dir" &&
  python3 -m http.server 8000 --bind 127.0.0.1 --directory "$sdk_dir"
```

Add `http://127.0.0.1:8000/posthog-defold.zip` under **Project → Dependencies**
and keep the server running while Defold fetches the library.
