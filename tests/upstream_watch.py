"""Regression tests for the monitor's issue lifecycle and FOSS path filtering."""
import json
import unittest
from unittest.mock import patch

from tools import upstream_watch as watch


class UpstreamMonitorTests(unittest.TestCase):
    def issue(self, state, body):
        return json.dumps([[{"number": 10, "state": state, "body": body}]])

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
            self.assertEqual(watch.changes(matrix, {}), ([], None))
            blob.side_effect = ["old", None]
            notices, candidate = watch.changes(matrix, {"PostHog FOSS": "reviewed"})
            self.assertEqual(candidate, "harness")
            self.assertIn("reviewed...current", notices[0])
            self.assertIn("wire.rs", notices[0])
            blob.reset_mock()
            self.assertEqual(watch.changes(matrix, {"PostHog FOSS": "current"}), ([], None))
            blob.assert_not_called()


if __name__ == "__main__":
    unittest.main()
