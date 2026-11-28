"""Compare PostHog references to reviewed revisions and maintain one tracking issue."""
import argparse
import json
import os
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


def changes(matrix, reviewed):
    notices = []
    harness = None
    compare = False
    for name, ref in matrix["references"].items():
        url = ref["url"]
        repo = url.removeprefix("https://github.com/")
        previous = reviewed.get(name, ref["commit"])
        label = "default branch"
        target = "HEAD"
        if name in {"Unity", "SDK harness"}:
            label = api(f"repos/{repo}/releases/latest")["tag_name"]
            target = quote(label, safe="")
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
            compare = True
        notices.append(f"- **{name}** ({label}) — {detail} "
                       f"[Compare `{previous[:8]}` to `{current[:8]}`]({url}/compare/{previous}...{current}). "
                       f"Accepted pin: `{ref['commit'][:8]}`.")
    return notices, harness if compare else None


def publish(repo, notices):
    issues = json.loads(gh("api", "--paginate", "--slurp",
                           f"repos/{repo}/issues?state=all&creator=github-actions%5Bbot%5D&per_page=100"))
    matches = [issue for page in issues for issue in page if MARKER in (issue["body"] or "") and "pull_request" not in issue]
    if len(matches) > 1:
        raise RuntimeError("Multiple upstream tracking issues found")
    issue = next(iter(matches), None)
    body = (MARKER + "\n\nWeekly comparison against reviewed PostHog revisions.\n\n"
            + "\n".join(notices) + "\n\nRecord the reviewed upstream SHA and disposition in "
            "`docs/upstream-review.json`. Advance accepted pins only after verifying the SDK.")
    if not notices and not issue:
        return
    if issue:
        state = "open" if notices else "closed"
        if issue["state"] == state and (not notices or issue["body"] == body):
            return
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


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--publish", metavar="OWNER/REPO", help="update the Actions bot tracking issue")
    args = parser.parse_args()
    matrix = json.loads((ROOT / "docs/parity.json").read_text())
    records = json.loads((ROOT / "docs/upstream-review.json").read_text())
    notices, candidate = changes(matrix, {name: entry["commit"] for name, entry in records.items()})
    print("\n".join(notices) or "Reviewed references are current.")
    if output := os.environ.get("GITHUB_OUTPUT"):
        with open(output, "a") as stream:
            print("candidate=" + (candidate or ""), file=stream)
    if args.publish:
        publish(args.publish, notices)
