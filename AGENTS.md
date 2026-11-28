# Working on PostHog for Defold

This is the Kelev Games community SDK. The shipped Lua modules live in
`posthog/`. The root `game.project` defines the library. Open
`sample/game.project` to run the interactive example.

- For work in a consuming game, use [integrate-posthog-defold](.agents/skills/integrate-posthog-defold/SKILL.md).
- For changes to this library, use [contribute-posthog-defold](.agents/skills/contribute-posthog-defold/SKILL.md) and follow [CONTRIBUTING.md](CONTRIBUTING.md), including disclosure and human review for agent-authored changes.

The [README](README.md#api) owns the public Lua API and [toolchain.json](tools/toolchain.json)
records the tested engine and runtime versions. The [verification matrix](docs/parity.md#verification)
identifies the SDK revision and environment behind each compatibility claim.
