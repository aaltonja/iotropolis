import os
from pathlib import Path
import subprocess
import tempfile
import unittest


class ResticWrapperTests(unittest.TestCase):
    def test_upload_limit_is_applied_and_invalid_values_fail_closed(self):
        source = (Path(__file__).resolve().parents[2] /
                  "os/ansible/roles/restic_backup/files/iotropolis-restic").read_text()
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for name in ("repository", "access-key-id", "secret-access-key", "password"):
                (root / name).write_text("fixture")
            args = root / "args"
            executable = root / "restic"
            executable.write_text('#!/bin/bash\nprintf "%s\\n" "$@" > "$ARGS_LOG"\n')
            executable.chmod(0o755)
            wrapper = root / "wrapper"
            wrapper.write_text(source.replace("/etc/iotropolis-backup", str(root)).replace(
                "/usr/bin/restic", str(executable)
            ))
            env = {**os.environ, "ARGS_LOG": str(args)}
            limit = root / "upload-limit-kib"
            limit.write_text("4096\n")
            result = subprocess.run(["bash", str(wrapper), "backup", "/private files"],
                                    env=env, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(args.read_text().splitlines(), [
                "--limit-upload", "4096", "-o", "s3.storage-class=STANDARD", "backup", "/private files",
            ])
            args.unlink()
            for value in ("0", "-1", "invalid", ""):
                limit.write_text(value)
                result = subprocess.run(["bash", str(wrapper), "backup"],
                                        env=env, capture_output=True, text=True)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("Invalid Restic upload limit", result.stderr)
                self.assertFalse(args.exists())
            limit.unlink()
            result = subprocess.run(["bash", str(wrapper), "backup"],
                                    env=env, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertFalse(args.exists())


if __name__ == "__main__":
    unittest.main()
