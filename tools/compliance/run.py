"""Run the pinned upstream client contracts with a packaged macOS Defold game."""
import argparse
import configparser
import hashlib
import json
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
ACCEPTED = json.loads((ROOT / "docs/parity.json").read_text())["references"]["SDK harness"]["commit"]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--harness", required=True, type=Path)
    parser.add_argument("--bob", required=True, type=Path)
    parser.add_argument("--java", default="java")
    parser.add_argument("--report", required=True, type=Path)
    parser.add_argument("--ref", default="HEAD", help="SDK revision to package")
    parser.add_argument("--sdk-zip", type=Path, help="use the downloaded release ZIP instead of rebuilding")
    parser.add_argument("--harness-commit", default=ACCEPTED, help="full reviewed upstream commit")
    parser.add_argument("--sdk-type", choices=["server", "client"], default="client")
    parser.add_argument("--suite", help="select one upstream suite")
    args = parser.parse_args()
    harness = args.harness.resolve()
    report = args.report.resolve()
    if report.suffix != ".json":
        parser.error("use a .json report path")
    if subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=harness, text=True).strip() != args.harness_commit:
        parser.error(f"checkout upstream harness {args.harness_commit}")
    if subprocess.check_output(["git", "status", "--porcelain"], cwd=harness).strip():
        parser.error("upstream harness checkout must be clean")
    pin = json.loads((ROOT / "tools/toolchain.json").read_text())["defold"][0]
    bob = args.bob.resolve()
    with bob.open("rb") as jar:
        if hashlib.file_digest(jar, "sha256").hexdigest() != pin["bob_sha256"]:
            parser.error(f"expected Defold {pin['version']} Bob")
    subprocess.run(["uv", "sync", "--frozen", "--no-dev"], cwd=harness, check=True)
    with tempfile.TemporaryDirectory(prefix="defold-compliance-") as tmp:
        work = Path(tmp)
        project = work / "game"
        shutil.copytree(ROOT / "tests/wire_sample", project)
        shutil.copyfile(Path(__file__).with_name("adapter.script"), project / "main/sample.script")
        archive = work / "sdk.zip"
        if args.sdk_zip:
            record = json.loads((ROOT / "docs/parity.json").read_text())["release_artifact"]
            if args.ref != record["tag"]:
                parser.error("--sdk-zip requires --ref to match the documented tag")
            shutil.copyfile(args.sdk_zip, archive)
        else:
            subprocess.run([sys.executable, ROOT / "tools/library_zip.py", args.ref, archive], check=True)
        revision = subprocess.check_output(["git", "rev-parse", args.ref + "^{commit}"], cwd=ROOT, text=True).strip()
        with archive.open("rb") as source:
            digest = hashlib.file_digest(source, "sha256").hexdigest()
        if args.sdk_zip and digest != record["sha256"]:
            parser.error("release ZIP checksum does not match docs/parity.json")
        print(f"SDK {revision} | ZIP SHA-256 {digest} | Defold {pin['version']} | harness {args.harness_commit}", flush=True)
        with zipfile.ZipFile(archive) as package:
            metadata = configparser.ConfigParser()
            metadata.read_string(package.read("posthog-defold/game.project").decode())
            sdk_version = metadata.get("project", "version", fallback="0.1.0")
            for lua in package.namelist():
                if lua.startswith("posthog-defold/posthog/") and lua.endswith(".lua"):
                    dest = project / lua.removeprefix("posthog-defold/")
                    dest.parent.mkdir(exist_ok=True, parents=True)
                    dest.write_bytes(package.read(lua))
        with socket.socket() as free_port:
            free_port.bind(("127.0.0.1", 0))
            mock_port = free_port.getsockname()[1]
        host = f"http://127.0.0.1:{mock_port}"
        with (project / "game.project").open("a") as settings:
            settings.write(f"\n[compliance]\nsdk_version = {sdk_version}\nhost = {host}\nworkspace = {work}\n")
        bundle = work / "bundle"
        subprocess.run([args.java, "-jar", bob, "--root", project, "--platform", "arm64-macos",
                        "--variant", "debug", "--archive", "--bundle-output", bundle,
                        "build", "bundle"], check=True)
        executable = next(bundle.glob("*.app/Contents/MacOS/*"))
        game = subprocess.Popen([executable])
        try:
            deadline = time.monotonic() + 30
            while not (work / "port").exists():
                if game.poll() is not None or time.monotonic() >= deadline:
                    raise RuntimeError("Defold control adapter failed to start")
                time.sleep(0.1)
            adapter_port = int((work / "port").read_text())
            report.parent.mkdir(parents=True, exist_ok=True)
            fresh_report = work / "harness-report.json"
            result = subprocess.run(["uv", "run", "--frozen", "--no-dev", "posthog-test-harness",
                                     "run", "--sdk-type", args.sdk_type, "--concurrency", "1",
                                     "--adapter-url", f"http://127.0.0.1:{adapter_port}",
                                     "--mock-port", str(mock_port), "--mock-url", host,
                                     *(["--suite", args.suite] if args.suite else []),
                                     "--report", fresh_report], cwd=harness)
            if not fresh_report.is_file():
                raise RuntimeError("Upstream harness did not produce a report")
            shutil.copyfile(fresh_report, report)
            summary = json.loads(fresh_report.read_text())
            if not summary["summary"]["total"]:
                raise RuntimeError(f"No scenarios executed for suite {args.suite!r}, profile {args.sdk_type!r}")
            if args.suite and not any(s["name"] == args.suite and s["total"] for s in summary["suites"]):
                raise RuntimeError(f"Requested suite {args.suite!r} did not execute")
            return result.returncode
        finally:
            game.terminate()
            try:
                game.wait(timeout=5)
            except subprocess.TimeoutExpired:
                game.kill()
                game.wait()


if __name__ == "__main__":
    sys.exit(main())
