import argparse
import io
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
from urllib.error import HTTPError
from urllib.parse import parse_qs

import notify


class NotificationTests(unittest.TestCase):
    def test_restore_status_has_explicit_scope_and_no_observer_state(self):
        for result, status in (("success", "completed"), ("failure", "failed")):
            with patch.dict(os.environ, {}, clear=True), patch("sys.argv", [
                "notify.py", "--stage", "restore", "--result", result,
                "--credentials", "/private/credentials",
            ]), patch.object(notify, "send") as sender:
                notify.main()
            text = sender.call_args.args[1]
            self.assertIn(f"Isolated S3 restore test: {status}", text)
            self.assertIn("no application startup or full node rebuild", text)

    def test_backup_status_is_fixed_and_requires_no_observer_state(self):
        for result, status in (("success", "completed"), ("failure", "failed")):
            with patch.dict(os.environ, {}, clear=True), patch("sys.argv", [
                "notify.py", "--stage", "backup", "--result", result,
                "--credentials", "/private/credentials",
            ]), patch.object(notify, "send") as sender:
                notify.main()
            self.assertEqual(sender.call_args.args[1],
                             f"Encrypted S3 backup: {status}.\nDetails remain on the Pi; this is not a restore test.")

    def test_backup_rejects_missing_result(self):
        with patch("sys.argv", [
            "notify.py", "--stage", "backup", "--credentials", "/private/credentials",
        ]), patch.object(notify, "send") as sender, patch("sys.stderr", new_callable=io.StringIO):
            with self.assertRaises(SystemExit):
                notify.main()
            sender.assert_not_called()

    def test_deployment_results_and_safe_content(self):
        for result, label in (("success", "completed"), ("failure", "failed"), ("cancelled", "cancelled")):
            text = notify.deployment_message(result, "aaltonja/iotropolis", "123", "2")
            self.assertIn(f"deployment: {label}", text)
            self.assertIn("/actions/runs/123/attempts/2", text)
            self.assertIn("health is not verified", text)
        for args in (
            ("unknown", "aaltonja/iotropolis", "123", "1"),
            ("success", "invalid\ntext", "123", "1"),
            ("success", "aaltonja/iotropolis", "../secret", "1"),
        ):
            with self.assertRaises(ValueError):
                notify.deployment_message(*args)

    def test_deployment_cli_does_not_require_observer_environment(self):
        with patch.dict(os.environ, {}, clear=True), patch("sys.argv", [
            "notify.py", "--stage", "deploy", "--result", "failure",
            "--credentials", "/private/credentials", "--run-id", "123", "--attempt", "1",
        ]), patch.object(notify, "send") as sender:
            notify.main()
        self.assertIn("deployment: failed", sender.call_args.args[1])

    def test_handler_instance_keeps_trigger_sources_separate(self):
        self.assertEqual(notify.stage_name("review-success-node-observer.service"), "review")
        self.assertEqual(notify.stage_name("review-failure-node-observer.service"), "review")
        self.assertEqual(notify.stage_name("review-node-observer.service"), "review")
        self.assertEqual(notify.stage_name("collector-node-observer-collect.service"), "collector")
        with self.assertRaises(argparse.ArgumentTypeError):
            notify.stage_name("unrelated")

    def test_success_and_failure_have_distinct_systemd_handlers(self):
        template = (
            Path(__file__).resolve().parents[2]
            / "os/ansible/roles/node_observer/templates/node-observer.service.j2"
        ).read_text()
        handlers = {
            line.split("=", 1)[0]: line.split("=", 1)[1]
            for line in template.splitlines()
            if line.startswith(("OnSuccess=", "OnFailure="))
        }
        self.assertNotEqual(handlers["OnSuccess"], handlers["OnFailure"])

    def test_digest_does_not_include_ai_text_or_internal_data(self):
        outcome = {
            "finding_count": 2, "partial": False,
            "pr_url": "https://github.com/aaltonja/iotropolis/pull/56",
            "summary": "TOKEN private report", "pod": "private-workload",
        }
        text = notify.message("review", "success", outcome, "aaltonja/iotropolis")
        self.assertIn("Findings: 2", text)
        self.assertIn(outcome["pr_url"], text)
        self.assertNotIn("TOKEN", text)
        self.assertNotIn("private-workload", text)

    def test_failure_never_uses_previous_success_or_exception_text(self):
        self.assertIn("review failed", notify.message(
            "review", "timeout", {"finding_count": 10}, "aaltonja/iotropolis"
        ))
        self.assertIn("review failed", notify.message("review", "success", None, "aaltonja/iotropolis"))
        self.assertIn("collection failed", notify.message("collector", "exit-code", None, "aaltonja/iotropolis"))

    def test_failure_message_uses_only_allowlisted_category(self):
        text = notify.message("review", "failure", {
            "failure_category": "copilot_transient",
            "detail": "TOKEN and private output",
        }, "aaltonja/iotropolis")
        self.assertIn("connection or rate-limit failure after retries", text)
        self.assertNotIn("TOKEN", text)
        with self.assertRaisesRegex(ValueError, "failure category"):
            notify.message("review", "failure", {
                "failure_category": "private exception text",
            }, "aaltonja/iotropolis")

    def test_partial_and_zero_finding_run_notifications(self):
        text = notify.message("review", "success", {
            "finding_count": 0, "partial": True, "pr_url": None,
        }, "aaltonja/iotropolis")
        self.assertIn("Findings: 0", text)
        self.assertIn("Telemetry incomplete", text)
        self.assertIn("No draft PR", text)

    def test_untrusted_url_and_count_cannot_be_sent(self):
        for value in (
            {"finding_count": "TOKEN", "partial": False, "pr_url": None},
            {"finding_count": 1, "partial": False, "pr_url": "https://evil.invalid/TOKEN"},
        ):
            with self.assertRaises(ValueError):
                notify.message("review", "success", value, "aaltonja/iotropolis")
        with self.assertRaises(ValueError):
            notify.outcome_path(Path("/tmp"), "../../private")

    def test_post_request_and_api_failure_without_token_leak(self):
        with tempfile.TemporaryDirectory() as temporary:
            credentials = Path(temporary)
            (credentials / "telegram-token").write_text("123:secret")
            (credentials / "telegram-chat-id").write_text("-456")
            response = io.BytesIO(json.dumps({"ok": True}).encode())
            with patch.object(notify, "urlopen", return_value=response) as request:
                notify.send(credentials, "Status only")
            sent = request.call_args.args[0]
            self.assertEqual(sent.method, "POST")
            self.assertEqual(parse_qs(sent.data.decode())["text"], ["Status only"])
            error = HTTPError("https://api.telegram.org/bot123:secret/sendMessage", 401, "secret", {}, None)
            with patch.object(notify, "urlopen", side_effect=error):
                with self.assertRaises(RuntimeError) as result:
                    notify.send(credentials, "Status only")
            error.close()
            self.assertNotIn("secret", str(result.exception))
            with patch.object(notify, "urlopen", return_value=io.BytesIO(b'{"ok": false}')):
                with self.assertRaisesRegex(RuntimeError, "rejected"):
                    notify.send(credentials, "Status only")

    def test_stop_hook_reads_only_current_invocation_and_removes_delivered_receipt(self):
        invocation = "a" * 32
        with tempfile.TemporaryDirectory() as temporary:
            state = Path(temporary)
            receipt = notify.outcome_path(state, invocation)
            receipt.parent.mkdir()
            receipt.write_text(json.dumps({"finding_count": 3, "partial": False, "pr_url": None}))
            with patch.dict(os.environ, {
                "MONITOR_INVOCATION_ID": invocation, "MONITOR_SERVICE_RESULT": "success",
                "CREDENTIALS_DIRECTORY": temporary,
            }), patch("sys.argv", ["notify.py", "--stage", "review", "--state", temporary]), patch.object(
                notify, "send"
            ) as sender:
                notify.main()
            self.assertIn("Findings: 3", sender.call_args.args[1])
            self.assertFalse(receipt.exists())

    def test_failure_hook_reports_current_safe_failure_category(self):
        invocation = "c" * 32
        with tempfile.TemporaryDirectory() as temporary:
            receipt = notify.outcome_path(Path(temporary), invocation)
            receipt.parent.mkdir()
            receipt.write_text(json.dumps({"failure_category": "copilot_auth"}))
            with patch.dict(os.environ, {
                "MONITOR_INVOCATION_ID": invocation, "MONITOR_SERVICE_RESULT": "failure",
                "CREDENTIALS_DIRECTORY": temporary,
            }), patch("sys.argv", [
                "notify.py", "--stage", "review", "--state", temporary,
            ]), patch.object(notify, "send") as sender:
                notify.main()
            text = sender.call_args.args[1]
            self.assertIn("Copilot rejected its credential", text)
            self.assertNotIn(invocation, text)
            self.assertFalse(receipt.exists())

    def test_successful_collection_does_not_send_duplicate_notification(self):
        with patch.dict(os.environ, {"MONITOR_SERVICE_RESULT": "success"}), patch(
            "sys.argv", ["notify.py", "--stage", "collector"]
        ), patch.object(notify, "send") as sender:
            notify.main()
        sender.assert_not_called()

    def test_delivery_failure_is_explicit_nonzero_and_preserves_receipt(self):
        with tempfile.TemporaryDirectory() as temporary:
            receipt = notify.outcome_path(Path(temporary), "b" * 32)
            receipt.parent.mkdir()
            receipt.write_text(json.dumps({"finding_count": 0, "partial": False, "pr_url": None}))
            with patch.dict(os.environ, {
                "MONITOR_INVOCATION_ID": "b" * 32, "MONITOR_SERVICE_RESULT": "success",
                "CREDENTIALS_DIRECTORY": temporary,
            }), patch("sys.argv", ["notify.py", "--stage", "review", "--state", temporary]), patch.object(
                notify, "send", side_effect=RuntimeError("secret")
            ), patch("sys.stderr", new_callable=io.StringIO) as stderr:
                with self.assertRaises(SystemExit) as result:
                    notify.main()
            self.assertEqual(result.exception.code, 1)
            self.assertTrue(receipt.exists())
            self.assertIn("notification failed", stderr.getvalue())
            self.assertNotIn("secret", stderr.getvalue())


if __name__ == "__main__":
    unittest.main()
