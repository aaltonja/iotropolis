import os
from pathlib import Path
import subprocess
import tempfile
import unittest


class RebootBackupGuardTests(unittest.TestCase):
    def test_oneshot_backup_states_prevent_reboot(self):
        template = (Path(__file__).resolve().parents[2] /
                    "os/ansible/roles/base/templates/maintenance-reboot.sh.j2").read_text()
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            trigger = root / "required"
            unit = root / "iotropolis-backup.service"
            trigger.touch()
            unit.touch()
            marker = root / "rebooted"
            for name, body in {
                "date": "echo 04",
                "systemctl": 'if [[ "$1" == show ]]; then echo "$BACKUP_STATE"; exit "$SHOW_RC"; fi; exit 3',
                "pgrep": "exit 1",
                "shutdown": f"touch '{marker}'",
            }.items():
                command = root / name
                command.write_text("#!/bin/bash\n" + body + "\n")
                command.chmod(0o755)
            rendered = template.replace("{{ node_timezone | quote }}", "UTC").replace(
                "/var/run/reboot-required", str(trigger)
            ).replace("/etc/systemd/system", str(root)).replace(
                "/usr/sbin/shutdown", str(root / "shutdown")
            )
            self.assertNotIn("/usr/sbin/shutdown", rendered)
            script = root / "guard"
            script.write_text(rendered)
            env = {**os.environ, "PATH": f"{root}:{os.environ['PATH']}", "SHOW_RC": "0"}
            for state in ("active", "activating", "deactivating", "reloading"):
                result = subprocess.run(["bash", str(script)], env={**env, "BACKUP_STATE": state},
                                        capture_output=True, text=True)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertFalse(marker.exists())
                self.assertIn("backup service is busy", result.stdout)
            for state, rc in (("unknown", "0"), ("", "1")):
                result = subprocess.run(["bash", str(script)],
                                        env={**env, "BACKUP_STATE": state, "SHOW_RC": rc},
                                        capture_output=True, text=True)
                self.assertNotEqual(result.returncode, 0)
                self.assertFalse(marker.exists())
            result = subprocess.run(["bash", str(script)],
                                    env={**env, "BACKUP_STATE": "inactive"},
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertTrue(marker.exists())


if __name__ == "__main__":
    unittest.main()
