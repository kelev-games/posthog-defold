# Maintaining parity

The reference release is evaluated at its immutable commit. Review the Unity
public facade, SDK-only methods, editor settings, configuration validation,
public supporting types, and observable transport and storage behavior. Read
the pinned cross-SDK scenarios when the Unity release predates a protocol or
when its behavior differs from the common contract.

Use `uv run --no-project tools/parity.py next --milestone v0.1` to find
unblocked rows. Update the matrix as each capability lands and regenerate the
status page with `uv run --no-project tools/parity.py render`. The check command
rejects a stale page. Keep stable IDs when updating source anchors. Add a row
for each new API or default and leave deferred or deliberately different
behavior visible.

For an upstream bump, compare the old and new Unity commits and SDK specs,
including upstream tests and the acceptance scenarios. Include the reference
changes and affected matrix rows in the same review. Record verification with
the SDK commit tested, the platform, the evidence kind, and the cases that
actually ran. Keep live PostHog and physical-device runs distinct from mock,
simulator, emulator, and browser runs.

## Unity repository standards review

The [upstream compliance run](upstream-compliance.md#recorded-result) updates the harness status from this repository review. Keep the passing and failing client contracts visible when reviewing future SDK releases.

The behavioral baseline is Unity 1.1.1. The repository-practices review also
covers the later default-branch snapshot at `1440ba49`, including changes
since that release. [Released reference](https://github.com/PostHog/posthog-unity/tree/79b930c851b0acc9a04ae2262745fc8402f71a58) · [Reviewed snapshot](https://github.com/PostHog/posthog-unity/tree/1440ba49d7bef0979c684250e1c3d94ede18b17b)

| Upstream material | Defold alignment and outstanding differences |
| --- | --- |
| README, Unity package manifest, sample, license, root and package changelogs | The Defold README owns installation and the Lua API reference. The module and project title identify community ownership. The ZIP ships the Kelev Games MIT license. The [changelog](../CHANGELOG.md) distinguishes tagged behavior from unreleased changes. |
| CONTRIBUTING, AGENTS, SDK handbook, public API snapshot, editor and formatter settings | Review public interfaces against published specs and document Lua-specific decisions. Defold tracks methods and behavior in the parity matrix. The Lua suite checks exported functions and client method names against a public API snapshot. Formatter checks and full inline API documentation remain open. |
| AI policy, PR template, issue forms, CODEOWNERS, PR title and stale workflows | The contributor guide and PR template cover accountability, API changes, reproducible evidence, and agent disclosure. Kelev Games owns support and triage. Unity's PostHog team assignments, organization membership checks, and stale automation belong to its repository. |
| Build scripts, CI, coverage settings, security workflow, Dependabot, SDK compliance adapter | Defold has deterministic Lua tests and packaged-app wire tests. Hosted CI runs the Lua suites, API snapshot, parity check and packaged Windows wire tests. The comparison workflow runs the accepted and candidate harnesses, and Dependabot tracks action updates. Measured coverage and static security scans remain open. The pinned harness has passed locally on the release ZIP. Local acceptance results cover only the cases listed in the matrix. |
| RELEASING, changesets, version scripts, release workflow and failure notifications | Use semantic versions, a tagged archive, release notes, and verification of the shipped artifact. Defold currently packages locally. Automated version synchronization, signed-commit enforcement, and hosted release workflows are separate governance and tooling decisions for the community repository. |
| SDK handbook on resource use, privacy, and diagnostics | Capture is bounded and consent is persisted. Queue persistence rewrites a snapshot on capture. The physical-device matrix records capture latency and frame intervals at the queue limit. Development builds bound exposure deduplication to 256 assignments. Applied metric variants still occupy one entry per flag key. Configurable delivery diagnostics remain open. |
| Pending upstream changesets | Retry retention, HTTP 413 splitting, obsolete acknowledgments, and failed flag decisions have corresponding Lua tests. Upstream now converts nonfinite numbers to null in its development branch. Defold v0.1 rejects the event with `invalid_properties`. Revisit this difference on the next baseline bump. Two replay changes concern screenshot orientation and background encoding, both relevant when replay is implemented. |

[Upstream contributor guidance](https://github.com/PostHog/posthog-unity/blob/1440ba49d7bef0979c684250e1c3d94ede18b17b/CONTRIBUTING.md) · [SDK design guidelines](https://posthog.com/handbook/engineering/sdks/guidelines) · [Upstream workflows](https://github.com/PostHog/posthog-unity/tree/1440ba49d7bef0979c684250e1c3d94ede18b17b/.github/workflows) · [Pending changesets](https://github.com/PostHog/posthog-unity/tree/1440ba49d7bef0979c684250e1c3d94ede18b17b/.changeset)

## Before the first public release

- Keep live config-version-2 experiment assignment marked unverified in the compatibility record. After publication, ask PostHog whether a development project can create a temporary v2 rule.
- Review the remaining standards gaps above and document which affect the supported release scope. Include resource bounds for a long-running game and a review of public-facing files and release assets.
- Confirm the approved public candidate matches the verified artifact. For a new tag or changed ZIP, repeat the packaged checks and record the new digest. The [compliance record](upstream-compliance.md#recorded-result) covers tagged releases and their scenario results.

Before changing GitHub visibility, review the reachable branches, tags, commit
metadata, release assets, pull requests, check links, Actions artifacts and logs.
Confirm that integrations can expose their historical links publicly. Confirm
the intended audience for game-specific evidence. Recheck the checksums on the
actual release asset and exercise it in a fresh sample. GitHub makes Actions
history visible when a repository becomes public. [GitHub visibility changes](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/managing-repository-settings/setting-repository-visibility)

After the approved switch, fetch both the latest-release URL and the versioned
library URL without GitHub credentials. Compare both downloads to the recorded
checksum. Open the sample in a clean Defold project, fetch its dependency, and
use **Send test event** to confirm delivery in a development project. Verify that the community support links
work for a signed-out reader, confirm the three required main-branch checks,
and review GitHub's public-fork Actions and security reporting settings.

## Tracking upstream changes

Upstream watch runs daily at 13:17 UTC and after changes to the watch or
review records land on main. Maintainers can also run it from the Actions
tab on the default branch. To preview findings from a
checkout, run `uv run --no-project tools/upstream_watch.py` with an authenticated
GitHub CLI. Unity and the SDK harness are tracked by stable GitHub release.
SDK specs are tracked by default-branch commit. For the FOSS server the
watch compares the contents of the protocol files referenced in the parity
matrix, including deletions. The monitor's file scope does not cover changes
confined to other server files.

The run summary and [tracking issue](https://github.com/kelev-games/posthog-defold/issues/2)
link to releases and diffs. Unity runtime files and SDK acceptance scenarios
appear alongside Defold cases mapped to changed paths, including renames.
These are review suggestions. Check the full diff for changes outside the
matrix or beyond GitHub's 300-file comparison limit.

The watch updates the issue when findings change, closes it when all
references are reviewed, and reopens it for later changes. After review,
add the full upstream commit and the disposition
to `docs/upstream-review.json`. This acknowledges the change. To adopt a new
baseline, update the reference in `docs/parity.json`, check the matrix rows,
rerun the affected tests, and record the evidence in the same PR.

Contract or FOSS protocol drift starts a read-only macOS comparison when
first detected and when the candidate harness changes. While review is
pending, Monday and manual runs repeat the comparison. The issue records
the candidate SHA and each pending comparison source for scheduling.
Check the Actions run for results
and rerun a failed comparison from Actions. PRs touching the comparison
runner or parity records also run it. Both harnesses exercise the same
tagged SDK in a packaged game. The job summary lists the results.
The downloadable Actions log includes the
harness output and five JSON records in the **Record comparison reports in the
run log** step. They follow the repository’s workflow log retention period.
To recover an individual report from a completed run, set `RUN_ID` to the
comparison workflow run ID and run:

```sh
gh api "repos/kelev-games/posthog-defold/actions/runs/$RUN_ID/logs" > comparison-logs.zip
unzip -p comparison-logs.zip '*/*_Record comparison reports in the run log.txt' |
  sed -n 's/^.*Z SDK_REPORT //p' |
  jq -es 'map(select(.report == "differences")) | if length == 1 then .[0].data else error("missing or duplicate report") end' > differences.json
```

The other record names are `accepted`, `candidate`, `accepted-inventory` and
`candidate-inventory`.

The 0.9.0 baseline uses its recorded client profile. Modern upstream calls a
`/batch/` envelope with `api_key` and `batch` the server wire format, even for
a game client. The candidate run selects the capture suite under that profile.
Review profile-only selection changes separately from added or removed contract
definitions. A green capture job establishes no new flag or live-server coverage.
When adopting a new harness pin, update the accepted profile alongside it.

The PR checks verify the documented release URL, packaged version and
checksum against GitHub’s release asset.
The release on GitHub must already exist before changing the documented current
release. Updating the reviewed upstream revisions never publishes an SDK.

## Dependency security

Keep [Dependabot alerts](https://github.com/kelev-games/posthog-defold/security/dependabot)
and automatic security updates enabled in repository settings. Dependabot
checks workflow action versions each weekday and groups routine upgrades.
Security fixes stay separate for prompt review.

The **Dependabot alerts** workflow checks all open alerts daily at 12:43 UTC,
on changes to its configuration, and on manual dispatch. It fails on any
open alert, including one without an available patch, or if the API cannot
confirm the result. Public logs contain only an aggregate count and a link.
Enable GitHub Actions failure notifications to receive reminders.

Review the advisory in Security, check the proposed patch and pinned action
SHA, and verify the SDK checks. For a CI-only pin update, confirm the diff,
mark `visual:none` in the PR body and rerun the required visual-evidence
check if needed. After merging, rerun **Dependabot alerts** on main to
confirm resolution. Keep unresolved findings in Security.
