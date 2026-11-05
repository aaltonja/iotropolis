import json
import os
from pathlib import Path
import subprocess
import sys
import textwrap
import types
import unittest
from unittest.mock import Mock, patch


WORKFLOW = Path(__file__).resolve().parents[2] / ".github/workflows/backup-freshness.yml"


class FreshnessWorkflowTests(unittest.TestCase):
    def test_python_steps_compile(self):
        for index, chunk in enumerate(WORKFLOW.read_text().split("<<'PY'\n")[1:]):
            compile(textwrap.dedent(chunk.split("\n          PY")[0]), f"workflow-{index}", "exec")

    def run_alert(self, delivered=False, delivery_error=False):
        source = textwrap.dedent(WORKFLOW.read_text().split("<<'PY'\n")[2].split("\n          PY")[0])
        bot = {"login": "github-actions[bot]"}
        issue = {"title": "Backup freshness: action required", "author": bot, "number": 123}
        comments = [{"body": "Backup freshness Telegram alert delivered.", "author": bot}] if delivered else []
        send = Mock(side_effect=RuntimeError("Telegram unavailable") if delivery_error else None)
        with patch.dict(sys.modules, {"notify": types.SimpleNamespace(send=send)}), \
             patch.dict(os.environ, {"TELEGRAM_TOKEN": "fixture", "TELEGRAM_CHAT": "fixture"}), \
             patch.object(subprocess, "check_output", side_effect=[
                 json.dumps([issue]).encode(), json.dumps({"url": "https://example.invalid/123", "comments": comments}).encode(),
             ]), patch.object(subprocess, "run") as run:
            if delivered:
                with self.assertRaises(SystemExit):
                    exec(source, {})
            elif delivery_error:
                with self.assertRaises(RuntimeError):
                    exec(source, {})
            else:
                exec(source, {})
            self.assertEqual(send.call_count, 0 if delivered else 1)
            self.assertEqual(run.call_count, 0 if delivered or delivery_error else 1)

    def test_existing_unalerted_incident_retries_delivery(self):
        self.run_alert()

    def test_delivered_incident_does_not_repeat(self):
        self.run_alert(delivered=True)

    def test_failed_delivery_does_not_mark_incident_delivered(self):
        self.run_alert(delivery_error=True)

    def test_normal_backup_success_hook_removed_but_failure_retained(self):
        service = (WORKFLOW.parents[2] / "os/ansible/roles/restic_backup/templates/iotropolis-backup.service.j2").read_text()
        self.assertNotIn("ExecStartPost=", service)
        self.assertIn("OnFailure=", service)
