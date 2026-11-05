import importlib.util
from datetime import datetime, timedelta, timezone
import fcntl
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch


spec = importlib.util.spec_from_file_location(
    "upgrade", Path(__file__).resolve().parents[2] / "os/ansible/roles/microk8s/files/upgrade.py"
)
upgrade = importlib.util.module_from_spec(spec)
spec.loader.exec_module(upgrade)


class UpgradeTests(unittest.TestCase):
    def test_only_single_minor_forward_or_same_version(self):
        self.assertTrue(upgrade.validate_step("v1.35.6", "1.36/stable"))
        self.assertFalse(upgrade.validate_step("v1.36.2", "1.36/stable"))
        for channel in ("1.37/stable", "1.34/stable", "latest/stable", "1.36/edge", "2.0/stable"):
            with self.assertRaises(ValueError):
                upgrade.validate_step("v1.35.6", channel)

    def test_confirmation_required_before_any_operation(self):
        with self.assertRaisesRegex(ValueError, "confirm-maintenance"):
            upgrade.run("1.36/stable", False)

    def test_unhealthy_or_multinode_cluster_refused(self):
        node = {"status": {"conditions": [{"type": "Ready", "status": "True"}]}}
        upgrade.ready({"items": [node]}, {"items": []}, {"items": []})
        for nodes in ([], [node, node]):
            with self.assertRaises(RuntimeError):
                upgrade.ready({"items": nodes}, {"items": []}, {"items": []})
        with self.assertRaises(RuntimeError):
            upgrade.ready({"items": [node]}, {"items": [{"status": {"phase": "Pending"}}]}, {"items": []})

    def test_pressure_and_unreconciled_controller_are_refused(self):
        node = {"status": {"conditions": [
            {"type": "Ready", "status": "True"}, {"type": "DiskPressure", "status": "True"},
        ]}}
        with self.assertRaises(RuntimeError):
            upgrade.ready({"items": [node]}, {"items": []}, {"items": []})
        node["status"]["conditions"].pop()
        controller = {"kind": "Deployment", "metadata": {"generation": 2},
                      "spec": {"replicas": 1},
                      "status": {"readyReplicas": 1, "observedGeneration": 1}}
        with self.assertRaises(RuntimeError):
            upgrade.ready({"items": [node]}, {"items": []}, {"items": [controller]})

    def test_active_backup_lock_prevents_any_cluster_operation(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            with (root / "job.lock").open("a") as lock:
                fcntl.flock(lock, fcntl.LOCK_EX)
                with patch.object(upgrade, "STATE", root), patch.object(
                    upgrade, "MAINTENANCE_LOCK", root / "maintenance.lock"
                ), patch.object(upgrade, "healthy") as health:
                    with self.assertRaisesRegex(RuntimeError, "busy"):
                        upgrade.run("1.36/stable", True)
                    health.assert_not_called()

    def test_stale_backup_prevents_snapshot_or_refresh(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "last-success.json").write_text(json.dumps({
                "completed_utc": (datetime.now(timezone.utc) - timedelta(days=2)).isoformat(),
            }))
            with patch.object(upgrade, "STATE", root), patch.object(
                upgrade, "MAINTENANCE_LOCK", root / "maintenance.lock"
            ), patch.object(upgrade, "healthy", return_value="v1.35.6"), patch.object(upgrade, "command") as cmd:
                with self.assertRaisesRegex(RuntimeError, "24h"):
                    upgrade.run("1.36/stable", True)
                cmd.assert_not_called()

    def test_matching_track_does_not_refresh(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            listing = b"Name Version Rev Tracking Publisher Notes\nmicrok8s v1.36.2 9095 1.36/stable canonical classic\n"
            with patch.object(upgrade, "STATE", root), patch.object(
                upgrade, "MAINTENANCE_LOCK", root / "maintenance.lock"
            ), patch.object(upgrade, "healthy", return_value="v1.36.2"), patch.object(
                upgrade, "command", return_value=listing
            ) as cmd:
                upgrade.run("1.36/stable", True)
                cmd.assert_called_once_with("snap", "list", "microk8s")
