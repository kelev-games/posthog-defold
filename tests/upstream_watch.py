"""Regression tests for the monitor's issue lifecycle and FOSS path filtering."""
import json
import unittest
from unittest.mock import patch

from tools import upstream_watch as watch


class UpstreamMonitorTests(unittest.TestCase):
    def test_review_records(self):
        matrix = json.loads((watch.ROOT / "docs/parity.json").read_text())
        records = json.loads((watch.ROOT / "docs/upstream-review.json").read_text())
        watch.reviewed_commits(matrix, records)
        for name, sha, note in [("Unity", "main", "reviewed"), ("Unity", "a" * 40, " "),
                                ("Unknown", "a" * 40, "reviewed")]:
            with self.assertRaises(ValueError):
                watch.reviewed_commits(matrix, {name: {"commit": sha, "disposition": note}})

    def test_release_and_spec_impact(self):
        matrix = {
            "references": {
                "Unity": {"url": "https://github.com/org/unity", "commit": "u"},
                "SDK specs": {"url": "https://github.com/org/specs", "commit": "s"},
                "SDK harness": {"url": "https://github.com/org/harness", "commit": "h"},
            },
            "rows": [{"reference": "Unity", "path": "old.cs", "acceptance": ["BATCH"]}],
            "cases": {"EXPOSURE": {"reference": "SDK specs", "path": "removed.feature"}},
        }
        metadata = {
            "repos/org/unity/releases/latest": {"tag_name": "v2"},
            "repos/org/unity/commits/v2": {"sha": "unity"},
            "repos/org/unity/compare/u...unity": {"files": [
                {"filename": "com.posthog.unity/Runtime/New.cs", "previous_filename": "old.cs"}]},
            "repos/org/specs/commits/HEAD": {"sha": "specs"},
            "repos/org/specs/compare/s...specs": {"files": [
                {"filename": "removed.feature"}, {"filename": "acceptance/public/new.feature"}]},
            "repos/org/harness/releases/latest": {"tag_name": "v3"},
            "repos/org/harness/commits/v3": {"sha": "h"},
        }
        with patch.object(watch, "api", side_effect=metadata.__getitem__):
            notices, candidate, drift = watch.changes(matrix, {})
            self.assertEqual(drift, ["SDK specs"])
            self.assertEqual(candidate, "h")
            self.assertIn("releases/tag/v2", notices[0])
            self.assertIn("BATCH", notices[0])
            self.assertIn("New.cs", notices[0])
            self.assertIn("EXPOSURE", notices[1])
            self.assertIn("new.feature", notices[1])
            self.assertIsNone(watch.changes(matrix, {"SDK specs": "specs"})[1])

    def test_large_comparison_warns_about_truncation(self):
        files = [{"filename": f"acceptance/{i}.feature"} for i in range(300)]
        summary = watch.impact({"cases": {}, "rows": []}, "SDK specs", files)
        self.assertIn("280 more", summary)
        self.assertIn("incomplete", summary)

    def issue(self, state, body):
        return json.dumps([[{"number": 10, "state": state, "body": body}]])

    def test_comparison_on_new_candidate(self):
        with patch.object(watch, "gh", return_value="[]") as gh, patch.object(watch.subprocess, "run") as post:
            self.assertTrue(watch.publish("org/sdk", ["spec"], "first"))
            body = json.loads(post.call_args.kwargs["input"])["body"]
            gh.return_value = self.issue("open", body)
            post.reset_mock()
            self.assertFalse(watch.publish("org/sdk", ["spec"], "first"))
            post.assert_not_called()
            self.assertFalse(watch.publish("org/sdk", ["other spec"], "first"))
            self.assertTrue(watch.publish("org/sdk", ["spec"], "second"))
            gh.return_value = self.issue("closed", body)
            self.assertTrue(watch.publish("org/sdk", ["spec"], "first"))

    def test_new_drift_with_same_harness(self):
        for source in ("SDK specs", "PostHog FOSS"):
            with self.subTest(source=source), patch.object(watch, "gh", return_value="[]") as gh, \
                    patch.object(watch.subprocess, "run") as post:
                harness = ["SDK harness"]
                both = harness + [source]
                for pending, expected in [(harness, True), (both, True), (both, False),
                                          (harness, False), (both, True)]:
                    self.assertEqual(watch.publish("org/sdk", pending, "same", pending), expected)
                    body = json.loads(post.call_args.kwargs["input"])["body"]
                    gh.return_value = self.issue("open", body)

    def test_issue_lifecycle(self):
        with patch.object(watch, "gh", return_value="[]") as gh, patch.object(watch.subprocess, "run") as post:
            watch.publish("org/sdk", [])
            post.assert_not_called()
            watch.publish("org/sdk", ["changed"])
            creation = json.loads(post.call_args.kwargs["input"])
            self.assertEqual(creation["title"], watch.TITLE)
            gh.return_value = self.issue("open", creation["body"])
            post.reset_mock()
            watch.publish("org/sdk", ["changed"])
            post.assert_not_called()
            watch.publish("org/sdk", [])
            self.assertEqual(json.loads(post.call_args.kwargs["input"]), {"state": "closed"})
            gh.return_value = self.issue("closed", creation["body"])
            watch.publish("org/sdk", ["next change"])
            payload = json.loads(post.call_args.kwargs["input"])
            self.assertEqual(payload["state"], "open")
            self.assertIn("next change", payload["body"])

    def test_foss_drift_and_review_checkpoint(self):
        refs = {"PostHog FOSS": {"url": "https://github.com/PostHog/posthog-foss", "commit": "baseline"},
                "SDK harness": {"url": "https://github.com/PostHog/posthog-sdk-test-harness", "commit": "harness"}}
        matrix = {"references": refs, "rows": [{"reference": "PostHog FOSS", "path": "wire.rs"}]}

        def metadata(path):
            if path.endswith("latest"):
                return {"tag_name": "1.0"}
            return {"sha": "harness" if "harness" in path else "current"}

        with patch.object(watch, "api", side_effect=metadata), patch.object(watch, "file_revision") as blob:
            blob.return_value = "same"
            self.assertEqual(watch.changes(matrix, {}), ([], None, []))
            blob.side_effect = ["old", None]
            notices, candidate, drift = watch.changes(matrix, {"PostHog FOSS": "reviewed"})
            self.assertEqual(drift, ["PostHog FOSS"])
            self.assertEqual(candidate, "harness")
            self.assertIn("reviewed...current", notices[0])
            self.assertIn("wire.rs", notices[0])
            blob.reset_mock()
            self.assertEqual(watch.changes(matrix, {"PostHog FOSS": "current"}), ([], None, []))
            blob.assert_not_called()


if __name__ == "__main__":
    unittest.main()
