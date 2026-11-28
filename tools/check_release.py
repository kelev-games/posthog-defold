"""Check the documented install against the asset downloaded from the tagged release."""
import configparser
import hashlib
import json
import subprocess
import tempfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def main():
    record = json.loads((ROOT / "docs/parity.json").read_text())["release_artifact"]
    tag, filename = record["tag"], record["file"]
    repo = "kelev-games/posthog-defold"
    link = f"https://github.com/{repo}/releases/download/{tag}/{filename}"
    readme = (ROOT / "README.md").read_text()
    with tempfile.TemporaryDirectory() as directory:
        subprocess.run(["gh", "release", "download", tag, "--repo", repo, "--pattern", filename,
                        "--dir", directory], check=True)
        archive = Path(directory) / filename
        digest = hashlib.sha256(archive.read_bytes()).hexdigest()
        with zipfile.ZipFile(archive) as package:
            metadata = configparser.ConfigParser()
            metadata.read_string(package.read("posthog-defold/game.project").decode())
    if ("v" + metadata["project"]["version"] != tag or digest != record["sha256"]
            or f"]({link})" not in readme or f"The release ZIP has SHA-256 `{digest}`" not in readme):
        raise SystemExit("README install link, checksum, parity record or packaged version disagree")
    print(tag, filename, digest)


if __name__ == "__main__":
    main()
