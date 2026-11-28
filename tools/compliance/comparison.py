"""Summarize recorded results separately from changes to the contract inventory."""
import argparse
import json
from pathlib import Path


def results(path):
    report = json.loads(path.read_text())
    cases = {f"{suite['name']}.{test['name']}": test["passed"]
             for suite in report["suites"] for test in suite["tests"]}
    if not cases or len(cases) != report["summary"]["total"]:
        raise ValueError(f"Empty or inconsistent harness report: {path}")
    return cases


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    root = parser.parse_args().directory
    runs, inventories = {}, {}
    for kind in ("accepted", "candidate"):
        runs[kind] = results(root / f"{kind}.json")
        inventories[kind] = set(json.loads((root / f"{kind}-inventory.json").read_text()))
        if not runs[kind].keys() <= inventories[kind]:
            raise ValueError(f"Unexpected {kind} cases")
        print(f"{kind}: {sum(runs[kind].values())}/{len(runs[kind])} passed, "
              f"{len(inventories[kind] - runs[kind].keys())} outside this run")
    old, new = runs.values()
    before, after = inventories.values()
    diff = {"added_contracts": sorted(after - before), "removed_contracts": sorted(before - after),
            "newly_selected": sorted(new.keys() - old.keys()),
            "no_longer_selected": sorted(old.keys() - new.keys()),
            "excluded_candidate": sorted(after - new.keys()),
            "failed_accepted": sorted(name for name in old if not old[name]),
            "failed_candidate": sorted(name for name in new if not new[name])}
    (root / "differences.json").write_text(json.dumps(diff, indent=2) + "\n")
    for key, cases in diff.items():
        print(f"{key}: {len(cases)}")
        if key.startswith("failed"):
            for name in cases:
                print(f"  {name}")
    return 1 if diff["failed_accepted"] or diff["failed_candidate"] else 0


if __name__ == "__main__":
    raise SystemExit(main())
