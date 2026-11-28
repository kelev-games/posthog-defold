---
name: contribute-posthog-defold
description: Change or verify the community PostHog Defold SDK itself, including the Lua API, persistent queue, flag semantics, release ZIP and upstream parity records.
---

Run commands from the SDK repository root. Read `CONTRIBUTING.md` for the
review and evidence requirements. For public behavior changes, trace the Lua
entry point through `posthog/`, check the existing public API snapshot and
consult the relevant pinned contract in `docs/parity.json`. Update affected
rows and regenerate `docs/parity.md` with `uv run --no-project tools/parity.py render`.

Run the deterministic suites with Lua 5.1 and check parity:

```sh
lua tests/capture.lua
lua tests/flags.lua
lua tests/exposure.lua
lua tests/public_api.lua
uv run --no-project tools/parity.py check
```

For storage, transport or packaging changes, exercise the ZIP through
`tools/wire_test.py` using the pinned toolchain and the affected target. The
[development commands](../../../README.md#development) build a ZIP from a Git
revision, so verify the revision includes the change. The wire fixture in
`tests/wire_sample/` runs without credentials. The interactive `sample/` is the
developer-facing example. For upstream comparisons, follow
[upstream compliance](../../../docs/upstream-compliance.md) and record the harness
revision, selected scenarios, and actual results.
