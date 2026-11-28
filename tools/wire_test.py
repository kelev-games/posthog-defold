"""Run the sample as a separate Defold project using a packaged SDK dependency."""

import argparse
import configparser
import zipfile
import functools
import gzip
import hashlib
import http.server
import json
import re
import shutil
import subprocess
import tempfile
import threading
import time
import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TOKEN = "sdk-sample-token"
RULE = "3f6b1c2e-7a4d-4b8e-9c21-5d0e8f7a6b13"
REQUEST = "7c0e5d1a-3b2f-4e5f-8a9c-0f1e2d3c4b5d"
PACKAGE = "org.example.posthogsdk"
PLATFORMS = {
    "macos": ("arm64-macos", ()),
    "windows": ("x86_64-win32", ()),
    "html5": ("wasm-web", ("--architectures", "wasm-web")),
    "ios-simulator": ("arm64_sim-ios", ("--architectures", "arm64_sim-ios",)),
    "android": ("arm64-android", ("--architectures", "arm64-android", "--bundle-format", "apk")),
}


class Scenario:
    def __init__(self, check_retry_after=False):
        self.sdk_version = "0.1.0"  # Archives preceding the project version field.
        self.check_retry_after = check_retry_after
        self.retry_not_before = 0
        self.done = threading.Event()
        self.lock = threading.Lock()
        self.error = None
        self.distinct_id = None
        self.batch = None
        self.attempts = 0

    def verify(self, path, body):
        if path == "/flags/?v=4":
            assert self.distinct_id is None, "unexpected duplicate flag fetch"
            assert set(body) == {"api_key", "distinct_id"}
            assert body["api_key"] == TOKEN
            self.distinct_id = body["distinct_id"]
            assert str(uuid.UUID(self.distinct_id, version=4)) == self.distinct_id
            return 200, {
                "requestId": REQUEST,
                "evaluatedAt": 1735689600000,
                "errorsWhileComputingFlags": False,
                "flags": {
                    "off": {"value": False, "metadata": {"config_version": 1, "payload": '{"label":"disabled"}'}},
                    "example-ui": {
                        "value": False,
                        "reason": {"code": "experiment_split"},
                        "metadata": {
                            "id": 412, "version": 9, "config_version": 2, "rule_type": "experiment",
                            "rule_id": RULE, "variant_key": "control", "payload": None,
                        },
                    },
                },
            }
        assert path == "/batch/", path
        assert body["api_key"] == TOKEN
        if self.attempts == 2:
            assert [event["event"] for event in body["batch"]] == ["sample_storage_verified"], body
            assert body["batch"][0]["distinct_id"] == self.distinct_id
            assert "$feature/example-ui" not in body["batch"][0]["properties"]
            self.attempts += 1
            return 200, {"status": "accepted"}
        assert len(body["batch"]) == 3, body
        assert re.fullmatch(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z", body["sent_at"])
        assert [event["event"] for event in body["batch"]] == [
            "$experiment_exposure", "$feature_flag_called", "sample_completed",
        ]
        ids = set()
        for event in body["batch"]:
            assert event["distinct_id"] == self.distinct_id
            assert event["properties"]["distinct_id"] == self.distinct_id
            assert event["properties"]["$lib"] == "posthog-defold"
            assert event["properties"]["$lib_version"] == self.sdk_version
            assert event["properties"]["$process_person_profile"] is False
            assert str(uuid.UUID(event["uuid"], version=4)) == event["uuid"]
            ids.add(event["uuid"])
        assert len(ids) == 3 and self.distinct_id not in ids
        exposure, called, metric = [event["properties"] for event in body["batch"]]
        assert exposure["$feature_flag"] == "example-ui"
        assert exposure["$feature_flag_response"] is False
        assert exposure["$feature_flag_variant_key"] == "control"
        assert exposure["$feature_flag_rule_id"] == RULE
        assert exposure["$feature_flag_request_id"] == REQUEST
        assert exposure["locally_evaluated"] is False
        assert "$feature_flag_config_version" not in exposure
        assert called["$feature_flag_config_version"] == 2
        assert metric["$feature/example-ui"] == "control"
        assert metric["count"] == 1
        assert "optional" not in metric and metric["ordered"] == [1, None, 3]
        self.attempts += 1
        if self.attempts == 1:
            if self.check_retry_after:
                self.retry_not_before = time.monotonic() + 8
            self.batch = body["batch"]
            return 503, {"status": "retry"}
        assert time.monotonic() >= self.retry_not_before, "retry preceded Retry-After deadline"
        assert self.attempts == 2, "unexpected duplicate delivery after success"
        assert body["batch"] == self.batch, "event changed on retry"
        return 200, {"status": "accepted"}


class Handler(http.server.SimpleHTTPRequestHandler):
    def end_headers(self):
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Headers", "Content-Type, Content-Encoding")
        self.send_header("Access-Control-Allow-Methods", "GET, HEAD, POST, OPTIONS")
        super().end_headers()

    def do_OPTIONS(self):
        self.send_response(204)
        self.end_headers()

    def do_POST(self):
        scenario = self.server.scenario
        with scenario.lock:
            try:
                data = self.rfile.read(int(self.headers["Content-Length"]))
                assert self.headers["Content-Type"].split(";")[0] == "application/json"
                compressed = scenario.gzip and self.path == "/batch/"
                assert self.headers.get("Content-Encoding") == ("gzip" if compressed else None)
                if compressed:
                    data = gzip.decompress(data)
                status, response = scenario.verify(self.path, json.loads(data))
            except Exception as error:
                scenario.error = error
                status, response = 400, {"status": "failed"}
            encoded = json.dumps(response).encode()
            self.send_response(status)
            if status == 503 and scenario.check_retry_after:
                self.send_header("Retry-After", "8")
                self.send_header("Access-Control-Expose-Headers", "Retry-After")
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(encoded)))
            self.end_headers()
            self.wfile.write(encoded)
            if scenario.error or (self.path == "/batch/" and status == 200 and scenario.attempts == 3):
                scenario.done.set()

    def log_message(self, *_args):
        pass


def launch(args, bundle, port, log, tmp, package):
    if args.platform == "macos":
        executable = next(bundle.glob("*.app/Contents/MacOS/*"))
        return subprocess.Popen([executable], stdout=log, stderr=subprocess.STDOUT)
    if args.platform == "windows":
        executable = next(bundle.glob("*/*.exe"))
        if args.windows_mesa:
            for library in ("opengl32.dll", "libgallium_wgl.dll"):
                shutil.copyfile(args.windows_mesa / library, executable.parent / library)
        return subprocess.Popen([executable, "--config=project.write_log_file=2",
                                 f"--config=project.log_dir={tmp.as_posix()}"],
                                cwd=executable.parent, stdout=log, stderr=subprocess.STDOUT)
    if args.platform == "html5":
        index = next(bundle.glob("*/index.html"))
        url = f"http://localhost:{port}/bundle/{index.parent.name}/"
        return subprocess.Popen([
            args.chrome, "--headless", "--enable-logging=stderr", "--enable-unsafe-swiftshader", "--use-angle=swiftshader",
            f"--user-data-dir={tmp / 'chrome'}", url,
        ], stdout=log, stderr=subprocess.STDOUT)
    if args.platform == "android":
        apk = next(bundle.rglob("*.apk"))
        subprocess.run(["adb", "reverse", f"tcp:{port}", f"tcp:{port}"], check=True)
        subprocess.run(["adb", "install", apk], check=True)
        subprocess.run([
            "adb", "shell", "am", "start", "-W", "-n", package + "/com.dynamo.android.DefoldActivity",
        ], check=True)
        return subprocess.Popen(
            ["adb", "logcat", "-d", "-s", "defold", "AndroidRuntime"], stdout=log, stderr=subprocess.STDOUT,
        )
    app = next(bundle.glob("*.app"))
    subprocess.run(["xcrun", "simctl", "install", args.simulator, app], check=True)
    return subprocess.Popen(
        ["xcrun", "simctl", "launch", "--console", args.simulator, package],
        stdout=log, stderr=subprocess.STDOUT,
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--check-retry-after", action="store_true",
        help="Require the sample to honor a server delay longer than its initial backoff",
    )
    parser.add_argument("zip", type=Path)
    parser.add_argument("--platform", choices=PLATFORMS, required=True)
    parser.add_argument("--bob", type=Path, required=True)
    parser.add_argument("--defold-version", default="1.14.1")
    parser.add_argument("--java", default="java")
    parser.add_argument("--windows-mesa", type=Path, help="Directory containing x64 Mesa OpenGL DLLs")
    parser.add_argument("--chrome", default="chromium")
    parser.add_argument("--simulator", default="booted")
    parser.add_argument("--variant", choices=("release", "debug", "headless"), default="release")
    parser.add_argument("--timeout", type=int, default=60)
    compression = parser.add_mutually_exclusive_group()
    compression.add_argument("--default-gzip", action="store_true", help="verify gzip with the SDK option omitted")
    compression.add_argument("--gzip", action="store_true", help="require valid gzip bodies on all batch requests")
    args = parser.parse_args()
    args.bob = args.bob.resolve()
    toolchain = json.loads((ROOT / "tools/toolchain.json").read_text())
    with args.bob.open("rb") as bob:
        checksum = hashlib.file_digest(bob, "sha256").hexdigest()
    expected = next(
        (release["bob_sha256"] for release in toolchain["defold"] if release["version"] == args.defold_version),
        None,
    )
    if not expected or checksum != expected:
        parser.error("Bob must match the selected release and checksum in tools/toolchain.json")

    with tempfile.TemporaryDirectory(prefix="posthog-defold-wire-") as directory:
        tmp = Path(directory)
        shutil.copyfile(args.zip, tmp / "posthog-defold.zip")
        handler = functools.partial(Handler, directory=tmp)
        with http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler) as server:
            server.scenario = Scenario(args.check_retry_after)
            server.scenario.gzip = args.gzip or args.default_gzip
            with zipfile.ZipFile(args.zip) as package:
                metadata = configparser.ConfigParser()
                metadata.read_string(package.read("posthog-defold/game.project").decode())
                server.scenario.sdk_version = metadata.get("project", "version", fallback="0.1.0")
            port = server.server_port
            worker = threading.Thread(target=server.serve_forever, daemon=True)
            worker.start()
            package = PACKAGE + ".run" + uuid.uuid4().hex
            try:
                project = tmp / "sample"
                bundle = tmp / "bundle"
                shutil.copytree(ROOT / "tests/wire_sample", project)
                compression_setting = "" if args.default_gzip else f"enable_compression = {int(args.gzip)}\n"
                with (project / "game.project").open("a") as config:
                    config.write(
                        f"\n[project]\ndependencies#0 = http://127.0.0.1:{port}/posthog-defold.zip\n"
                        f"\n[posthog]\nhost = http://127.0.0.1:{port}\n"
                        f"{compression_setting}"
                        f"storage_id = posthog-defold-smoke-{uuid.uuid4().hex}\n"
                        f"\n[android]\npackage = {package}\n"
                        f"\n[ios]\nbundle_identifier = {package}\n"
                    )
                platform, options = PLATFORMS[args.platform]
                subprocess.run([
                    args.java, "-jar", args.bob, "--root", project,
                    "--platform", platform, "--variant", args.variant, "--archive", "--bundle-output", bundle,
                    *options, "resolve", "build", "bundle",
                ], check=True, timeout=180)
                assert list((project / ".internal" / "lib").glob("*.zip")), "Bob did not fetch the library"
                log_path = tmp / "sample.log"
                with log_path.open("w") as log:
                    process = launch(args, bundle, port, log, tmp, package)
                    try:
                        if not server.scenario.done.wait(args.timeout):
                            raise TimeoutError(
                                f"sample did not finish (flags seen: {server.scenario.distinct_id is not None}, "
                                f"batch attempts: {server.scenario.attempts}, process status: {process.poll()})"
                            )
                        if server.scenario.error:
                            raise server.scenario.error
                    except Exception:
                        if args.platform == "android":
                            subprocess.run(["adb", "logcat", "-d", "-s", "defold", "AndroidRuntime"], check=False)
                        else:
                            print(log_path.read_text(errors="replace")[-12000:])
                            engine_log = tmp / "log.txt"
                            if engine_log.exists():
                                print(engine_log.read_text(errors="replace")[-12000:])
                        raise
                    finally:
                        if process.poll() is None:
                            process.terminate()
                            try:
                                process.wait(timeout=5)
                            except subprocess.TimeoutExpired:
                                process.kill()
                                process.wait()
            finally:
                if args.platform == "android":
                    subprocess.run(["adb", "uninstall", package], check=False, capture_output=True)
                    subprocess.run(["adb", "reverse", "--remove", f"tcp:{port}"], check=False, capture_output=True)
                elif args.platform == "ios-simulator":
                    subprocess.run(["xcrun", "simctl", "uninstall", args.simulator, package],
                                   check=False, capture_output=True)
                server.shutdown()
                worker.join()
    print(f"PASS DEFOLD-WIRE ({args.platform})")


if __name__ == "__main__":
    main()
