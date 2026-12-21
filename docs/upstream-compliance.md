# Upstream client compliance

This community SDK uses PostHog’s SDK test harness 0.9.0, pinned to its recorded reference revision. The runner selects the upstream client profile and advertises the SDK’s legacy batch protocol, `capture_v0`. It executes all scenarios the harness selects for that combination. [Harness and contracts](https://github.com/PostHog/posthog-sdk-test-harness/tree/68498bcf3ae95ac941476e6ca3d42d6086e1c7fd)

## Run on Apple Silicon macOS

Use the JDK and Defold 1.14.1 Bob JAR pinned in [toolchain.json](../tools/toolchain.json). From the SDK checkout, run the following with a clean upstream checkout. The runner uses uv and the upstream lockfile to install the harness’s Python environment.

```sh
git clone https://github.com/PostHog/posthog-sdk-test-harness.git .cache/posthog-sdk-test-harness
git -C .cache/posthog-sdk-test-harness checkout --detach 68498bcf3ae95ac941476e6ca3d42d6086e1c7fd
uv run --no-project tools/compliance/run.py \
  --harness .cache/posthog-sdk-test-harness \
  --bob /path/to/bob.jar --java /path/to/java \
  --report dist/upstream-compliance.json
```

The default SDK revision is `HEAD`. Use `--ref v0.5.0` for the current release. The runner prints the revision and ZIP digest, stages its Lua modules in the sample, and builds and launches the graphical game. The upstream CLI writes per-scenario results to the requested JSON file and exits nonzero when a scenario fails.

## What runs

The test-only control server listens on loopback. The upstream CLI starts its mock ingestion service on an ephemeral port and binds it to all interfaces. The SDK sends only to that mock’s loopback address. Run one suite at a time per adapter. Each scenario gets a fresh installation and uses Defold’s clock, JSON, snapshot serialization and HTTP client. The upstream mock observes the actual requests.

A harness capture calls the SDK’s public capture method. The adapter forwards the supplied per-event identity and capture retry budget. The SDK assigns the event UUID. It also accepts an optional capture timestamp and gzip configuration forwarded by the adapter. The adapter reads back the UUID. It disables flag preloading for these capture tests. A harness flush drives the SDK until the queue drains or the active retry sequence ends, with a 100-second deadline. The game API itself remains asynchronous.

The pinned contract has 145 scenarios. It selects 26 legacy client capture scenarios. It excludes six server-only legacy capture scenarios, 16 server-only feature flag scenarios and 97 scenarios for the newer capture protocol. The SDK’s packaged wire and live experiment tests provide separate coverage for flags and exposure. [SDK verification matrix](parity.md#verification)

## Recorded result

The v0.5.0 ZIP passed all 26 applicable client capture scenarios on harness 0.9.0 with Defold 1.14.1 on Apple Silicon macOS.

The v0.4.0 library passed 26/26 applicable client capture scenarios on harness 0.9.0 and 30/30 batch-format capture scenarios on each of 1.36.0 and 1.37.0, using Defold 1.14.1 on Apple Silicon macOS. The verification matrix includes pre-launch results identified by their original SDK revisions. [Verification matrix](parity.md#verification)
