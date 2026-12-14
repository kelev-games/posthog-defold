# Contributing to the Defold community SDK

Kelev Games maintains this SDK. For a bug report,
include the SDK tag, Defold version, platform, reproduction steps, and expected
and observed results. Remove credentials and player data from examples and
logs. For a feature request, describe what the game needs to do.

For a change to a public method, option, or event, check the pinned SDK specs
and existing Lua API first. Link the relevant spec or discuss the proposed API
with a Defold SDK maintainer when the contract is still open. Document any
intentional difference and the effect on existing games. Update the README
and the affected parity rows together. [Maintaining parity](docs/maintaining-parity.md)

Use a focused branch and a Conventional Commit title. Run the Lua tests and
parity check in the README. For changes to storage, HTTP, or packaging, run
the separate Defold sample from the ZIP on the affected platforms. The Lua
tests use fake time, storage, and transport. The packaged sample uses a local
HTTP server. Both test paths run without PostHog credentials. Record actual
commands, platforms, and remaining gaps in the PR. [Development commands](README.md#development)

Contributors own their submissions, including AI-assisted changes. Review
the diff, explain the design, disclose agent assistance, and share reproducible
evidence. Share only context suitable for a public repository. Contributions
are licensed under the [MIT license](LICENSE).

This project uses CI and CodeRabbit for pull request review. Human approval
is optional. Check the required CI results and CodeRabbit’s latest review
for the current commit. Address actionable feedback and rerun affected tests.
If automatic review did not start, use **Trigger review** in CodeRabbit’s
status comment or comment `@coderabbitai review` on the PR. If CodeRabbit
skips a bot-authored PR, report the reason separately from the CI results.

For releases, describe user-visible changes, compatibility implications, and
migration steps. Choose a semantic version, synchronize the SDK version sent
on events and the wire-test expectation, and build the ZIP from the release
tag. Verify the same ZIP in the sample, record its checksum and test results,
and attach the verified file to the community repository’s release.
