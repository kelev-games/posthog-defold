"""Compare PostHog references to reviewed revisions and maintain one tracking issue."""
import argparse
import json
import os
import re
import subprocess
from pathlib import Path
from urllib.parse import quote

ROOT = Path(__file__).resolve().parents[1]
TITLE = "Review upstream PostHog SDK changes"
MARKER = "<!-- posthog-defold-upstream-watch -->"


def gh(*args):
    return subprocess.check_output(["gh", *args], text=True).strip()


def api(path):
    return json.loads(gh("api", path))


def file_revision(repo, ref, path):
    # A missing path can be an upstream rename. All other API failures stop the run.
    result = subprocess.run(["gh", "api", f"repos/{repo}/contents/{quote(path)}?ref={ref}",
                             "--jq", ".sha"], capture_output=True, text=True)
    if result.returncode == 0:
        return result.stdout.strip()
    if "(HTTP 404)" in result.stderr:
        return None
    raise RuntimeError(result.stderr.strip())


def reviewed_commits(matrix, records):
    for name, record in records.items():
        if (name not in matrix["references"] or not re.fullmatch("[0-9a-f]{40}", record["commit"])
                or not record["disposition"].strip()):
            raise ValueError(f"Invalid review for {name}")
    return {name: record["commit"] for name, record in records.items()}


def impact(matrix, name, files):
    paths = {f[key] for f in files for key in ("filename", "previous_filename") if key in f}
    cases = {case for case, entry in matrix["cases"].items()
             if entry["reference"] == name and entry["path"] in paths}
    for row in matrix["rows"]:
        if row["reference"] == name and row["path"] in paths:
            cases.update(row["acceptance"])
    lines = []
    if cases:
        lines.append("Check Defold cases " + ", ".join(f"`{case}`" for case in sorted(cases)) + ".")
    prefix, suffix = (("acceptance/", ".feature") if name == "SDK specs"
                      else ("com.posthog.unity/Runtime/", ".cs"))
    sources = sorted(quote(path.removeprefix(prefix)) for path in paths
                     if path.startswith(prefix) and path.endswith(suffix))
    if sources:
        listing = ", ".join(f"`{path}`" for path in sources[:20])
        if len(sources) > 20:
            listing += f" and {len(sources) - 20} more"
        lines.append(f"Changed sources include {listing}.")
    if len(files) >= 300:
        lines.append("GitHub's file list may be incomplete. Check the full diff locally.")
    return "".join("\n  - " + line for line in lines)


def changes(matrix, reviewed):
    notices = []
    harness = None
    drift = []
    for name, ref in matrix["references"].items():
        url = ref["url"]
        repo = url.removeprefix("https://github.com/")
        previous = reviewed.get(name, ref["commit"])
        label = "default branch"
        target = "HEAD"
        if name in {"Unity", "SDK harness"}:
            label = api(f"repos/{repo}/releases/latest")["tag_name"]
            target = quote(label, safe="")
            label = f"[{target}]({url}/releases/tag/{target})"
        current = api(f"repos/{repo}/commits/{target}")["sha"]
        if name == "SDK harness":
            harness = current
        if current == previous:
            continue
        if name == "PostHog FOSS":
            paths = sorted({row["path"] for row in matrix["rows"] if row["reference"] == name})
            if not paths:
                raise ValueError("No FOSS protocol paths in the parity matrix")
            changed = []
            for path in paths:
                before = file_revision(repo, previous, path)
                after = file_revision(repo, current, path)
                if before is None and after is None:
                    raise ValueError(f"Unresolved FOSS parity path: {path}")
                if before != after:
                    changed.append(path)
            if not changed:
                continue
            detail = "Wire-format sources: " + ", ".join(f"`{p}`" for p in changed)
        else:
            detail = {"Unity": "Review public APIs, defaults and release notes.",
                      "SDK specs": "Triage contract changes for implemented Defold capabilities.",
                      "SDK harness": "Compare selected capture scenarios and archive both reports."}[name]
        if name in {"SDK harness", "SDK specs", "PostHog FOSS"}:
            drift.append(name)
        summary = ""
        if name in {"Unity", "SDK specs"}:
            diff = api(f"repos/{repo}/compare/{previous}...{current}")
            summary = impact(matrix, name, diff["files"])
        notices.append(f"- **{name}** ({label}) — {detail} "
                       f"[Compare `{previous[:8]}` to `{current[:8]}`]({url}/compare/{previous}...{current}). "
                       f"Accepted pin: `{ref['commit'][:8]}`.{summary}")
    return notices, harness if drift else None, drift


def publish(repo, notices, candidate=None, drift=()):
    issues = json.loads(gh("api", "--paginate", "--slurp",
                           f"repos/{repo}/issues?state=all&creator=github-actions%5Bbot%5D&per_page=100"))
    matches = [issue for page in issues for issue in page if MARKER in (issue["body"] or "") and "pull_request" not in issue]
    if len(matches) > 1:
        raise RuntimeError("Multiple upstream tracking issues found")
    issue = next(iter(matches), None)
    previous = issue["body"] if issue and issue["state"] == "open" else ""
    markers = [f"<!-- capture candidate {candidate} -->"] if candidate else []
    markers.extend(f"<!-- pending {name} -->" for name in drift)
    needs_comparison = any(marker not in previous for marker in markers)
    body = (MARKER + "".join(markers) + "\n\nDaily comparison against reviewed PostHog revisions. "
            f"[Watch runs](https://github.com/{repo}/actions/workflows/upstream-watch.yml)\n\n"
            + "\n".join(notices) + "\n\nRecord the reviewed upstream SHA and disposition in "
            "`docs/upstream-review.json`. Advance accepted pins only after verifying the SDK.")
    if not notices and not issue:
        return False
    if issue:
        state = "open" if notices else "closed"
        if issue["state"] == state and (not notices or issue["body"] == body):
            return False
        payload = {"state": state}
        if notices:
            payload["body"] = body
        endpoint = f"repos/{repo}/issues/{issue['number']}"
        method = "PATCH"
    else:
        payload = {"title": TITLE, "body": body}
        endpoint, method = f"repos/{repo}/issues", "POST"
    subprocess.run(["gh", "api", "--method", method, endpoint, "--input", "-", "--silent"],
                   input=json.dumps(payload), text=True, check=True)
    return needs_comparison


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--publish", metavar="OWNER/REPO", help="update the Actions bot tracking issue")
    args = parser.parse_args()
    matrix = json.loads((ROOT / "docs/parity.json").read_text())
    records = json.loads((ROOT / "docs/upstream-review.json").read_text())
    notices, candidate, drift = changes(matrix, reviewed_commits(matrix, records))
    report = "\n".join(notices) or "Reviewed references are current."
    print(report)
    if summary := os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(summary, "a") as stream:
            print(report, file=stream)
    needs_comparison = publish(args.publish, notices, candidate, drift) if args.publish else False
    if output := os.environ.get("GITHUB_OUTPUT"):
        with open(output, "a") as stream:
            print("candidate=" + (candidate or ""), file=stream)
            print(f"needs_comparison={str(needs_comparison).lower()}", file=stream)
