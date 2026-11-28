"""Create the importable Defold library ZIP for a Git revision."""

import argparse
import os
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ref")
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    args.output.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run([
        "git", "archive", "--format=zip", "--prefix=posthog-defold/",
        # Stable ZIP metadata lets a release record its own archive checksum.
        "--mtime=2000-01-01T00:00:00Z",
        f"--output={args.output.resolve()}", f"{args.ref}^{{tree}}", "game.project", "posthog", "LICENSE",
    ], cwd=ROOT, env={**os.environ, "TZ": "UTC"}, check=True)


if __name__ == "__main__":
    main()
