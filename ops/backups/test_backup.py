from contextlib import contextmanager
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import backup


class BackupTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        for key, value in {
            "STATE": self.root, "STAGING": self.root / "staging",
            "JOURNAL": self.root / "paused.json",
            "MAINTENANCE_LOCK": self.root / "operation.lock",
        }.items():
            p = patch.object(backup, key, value)
            p.start()
            self.addCleanup(p.stop)

    def test_atomic_journal(self):
        backup.atomic_json(backup.JOURNAL, {"replicas": 1})
        self.assertEqual(json.loads(backup.JOURNAL.read_text()), {"replicas": 1})
        self.assertFalse(backup.JOURNAL.with_suffix(".tmp").exists())

    def test_pause_recovers_on_copy_failure(self):
        controller = {"spec": {"replicas": 1, "selector": {"matchLabels": {"app": "test"}}}}
        with patch.object(backup, "obj", side_effect=[controller, {"items": []}]), \
             patch.object(backup, "scale") as scale, \
             patch.object(backup, "recover") as recover:
            with self.assertRaisesRegex(RuntimeError, "copy failed"):
                with backup.paused(backup.APPS[0]):
                    raise RuntimeError("copy failed")
            scale.assert_called_once_with(backup.APPS[0], 1, 0)
            recover.assert_called_once()

    def test_scale_failure_still_attempts_recovery(self):
        controller = {"spec": {"replicas": 1, "selector": {"matchLabels": {"app": "test"}}}}
        with patch.object(backup, "obj", return_value=controller), \
             patch.object(backup, "scale", side_effect=RuntimeError("scale failed")), \
             patch.object(backup, "recover") as recover:
            with self.assertRaisesRegex(RuntimeError, "scale failed"):
                with backup.paused(backup.APPS[0]):
                    self.fail("Copy must not run")
            recover.assert_called_once()

    def test_recovery_retains_journal_until_rollout_ready(self):
        backup.atomic_json(backup.JOURNAL, {"app": backup.APPS[0], "replicas": 1})
        with patch.object(backup, "obj", return_value={"spec": {"replicas": 0}}), \
             patch.object(backup, "scale") as scale, \
             patch.object(backup, "kube", side_effect=subprocess.TimeoutExpired("rollout", 330)):
            with self.assertRaises(subprocess.TimeoutExpired):
                backup.recover()
            self.assertTrue(backup.JOURNAL.exists())
            scale.assert_called_once_with(backup.APPS[0], 0, 1)

    def test_recovery_does_not_override_changed_replica_count(self):
        backup.atomic_json(backup.JOURNAL, {"app": backup.APPS[0], "replicas": 1})
        with patch.object(backup, "obj", return_value={"spec": {"replicas": 2}}), \
             patch.object(backup, "scale") as scale:
            with self.assertRaisesRegex(RuntimeError, "Replica conflict"):
                backup.recover()
            scale.assert_not_called()
            self.assertTrue(backup.JOURNAL.exists())

    def test_successful_recovery_removes_journal(self):
        backup.atomic_json(backup.JOURNAL, {"app": backup.APPS[0], "replicas": 1})
        with patch.object(backup, "obj", return_value={"spec": {"replicas": 1}}), \
             patch.object(backup, "kube"):
            backup.recover()
        self.assertFalse(backup.JOURNAL.exists())

    def test_failed_prepare_never_uploads_or_prunes(self):
        with patch.object(backup, "recover"), \
             patch.object(backup, "prepare", side_effect=RuntimeError("prepare failed")), \
             patch.object(backup.subprocess, "run") as run:
            with self.assertRaisesRegex(RuntimeError, "prepare failed"):
                backup.run(retention=True)
            run.assert_not_called()
            self.assertFalse((backup.STATE / "last-success.json").exists())

    def test_failed_upload_never_promotes_or_prunes(self):
        with patch.object(backup, "recover"), patch.object(backup, "prepare"), \
             patch.object(backup.subprocess, "run", side_effect=subprocess.CalledProcessError(3, "restic")) as run:
            with self.assertRaises(subprocess.CalledProcessError):
                backup.run(retention=True)
            self.assertEqual(run.call_count, 1)
            self.assertIn("pending-production", run.call_args.args[0])
            self.assertFalse((backup.STATE / "last-success.json").exists())

    def test_upload_runs_after_maintenance_lock_is_released(self):
        held = []

        @contextmanager
        def lock(path, nonblocking=False):
            held.append(path)
            try:
                yield
            finally:
                held.remove(path)

        def command(args, **kwargs):
            self.assertNotIn(backup.MAINTENANCE_LOCK, held)
            if args[1] == "backup":
                kwargs["stdout"].write(json.dumps({"message_type": "summary", "snapshot_id": "test"}) + "\n")

        with patch.object(backup, "locked", side_effect=lock), \
             patch.object(backup, "recover"), patch.object(backup, "prepare"), \
             patch.object(backup.subprocess, "run", side_effect=command) as run:
            backup.run(retention=False)
            self.assertFalse(any(c.args[0][1] in ("forget", "prune") for c in run.call_args_list))
            self.assertTrue((backup.STATE / "last-success.json").exists())

    def test_vanished_files_allowed_only_in_warm_copy(self):
        with patch.object(backup.subprocess, "run", return_value=subprocess.CompletedProcess([], 24)):
            backup.sync(Path("/source"), Path("/destination"), warm=True)
            with self.assertRaises(subprocess.CalledProcessError):
                backup.sync(Path("/source"), Path("/destination"))

    def test_retention_keeps_accepted_recovery_and_publishes_only_after_success(self):
        def command(args, **kwargs):
            if args[1] == "backup":
                kwargs["stdout"].write(json.dumps({"message_type": "summary", "snapshot_id": "test"}) + "\n")

        with patch.object(backup, "recover"), patch.object(backup, "prepare"), \
             patch.object(backup.subprocess, "run", side_effect=command) as run:
            backup.run(retention=True)
            calls = [c.args[0] for c in run.call_args_list]
            forget = next(c for c in calls if c[1] == "forget")
            self.assertEqual(forget[forget.index("--keep-tag") + 1], "recovery-accepted")
            self.assertEqual(calls[-1][-1], "publish")

    def test_failed_heartbeat_does_not_record_success(self):
        def command(args, **kwargs):
            if args[1] == "backup":
                kwargs["stdout"].write(json.dumps({"message_type": "summary", "snapshot_id": "test"}) + "\n")
            if args[-1] == "publish":
                raise subprocess.CalledProcessError(1, args)

        with patch.object(backup, "recover"), patch.object(backup, "prepare"), \
             patch.object(backup.subprocess, "run", side_effect=command):
            with self.assertRaises(subprocess.CalledProcessError):
                backup.run(retention=False)
        self.assertFalse((backup.STATE / "last-success.json").exists())

    def test_invalid_source_never_becomes_delete_target(self):
        pvc = {"status": {"phase": "Bound"}, "spec": {"volumeName": "test"}}
        pv = {"spec": {"hostPath": {"path": str(self.root)}}}
        with patch.object(backup, "obj", side_effect=[pvc, pv]):
            with self.assertRaisesRegex(RuntimeError, "individual MicroK8s"):
                backup.volume(backup.APPS[0])


if __name__ == "__main__":
    unittest.main()
