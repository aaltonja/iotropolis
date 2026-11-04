import gzip
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


JOBS = Path(__file__).resolve().parent


class BackupScriptTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.work = self.root / "work"
        self.work.mkdir()
        self.calls = self.root / "calls.jsonl"
        self.upload = self.root / "uploaded"
        self.env = {
            **os.environ,
            "PATH": f"{self.bin}:{os.environ['PATH']}",
            "TMPDIR": str(self.work),
            "CALLS": str(self.calls),
            "UPLOAD": str(self.upload),
            "NAMESPACE": "nextcloud",
            "RELEASE_NAME": "nextcloud",
            "TARGET_POD": "nextcloud-test",
            "POD_LABEL_SELECTOR": "",
            "CONTAINER_NAME": "",
            "S3_BUCKET_BASE_PATH": "test-bucket/shared-prefix",
            "AWS_ACCESS_KEY_ID": "test",
            "AWS_SECRET_ACCESS_KEY": "test",
            "AWS_REGION": "eu-north-1",
            "AWS_STORAGE_CLASS": "STANDARD",
            "BACKUP_SOURCE_DIR": "/data with spaces",
            "DB_POD": "nextcloud-db-0",
            "DB_USER": "nextcloud",
            "DB_NAME": "nextcloud",
            "KUBECTL_RC": "0",
            "AWS_RC": "0",
        }
        self.mock("kubectl", """
import os, sys
if sys.argv[1] == "get":
    print("discovered-pod", end="")
else:
    sys.stdout.buffer.write(b"SELECT 1;\\n")
sys.exit(int(os.environ["KUBECTL_RC"]))
""")
        self.mock("aws", """
import os, shutil, stat, sys
assert sys.argv[1:3] == ["s3", "cp"], "Only upload is permitted"
assert stat.S_IMODE(os.stat(sys.argv[3]).st_mode) == 0o600
assert stat.S_IMODE(os.stat(os.path.dirname(sys.argv[3])).st_mode) == 0o700
if os.environ["AWS_RC"] == "0":
    shutil.copyfile(sys.argv[3], os.environ["UPLOAD"])
sys.exit(int(os.environ["AWS_RC"]))
""")

    def mock(self, name, body):
        path = self.bin / name
        path.write_text(
            "#!" + shutil.which("python3") + "\n"
            "import json, os, sys\n"
            "with open(os.environ['CALLS'], 'a') as log:\n"
            "    log.write(json.dumps([os.path.basename(sys.argv[0]), *sys.argv[1:]]) + '\\n')\n"
            + body
        )
        path.chmod(0o755)

    def run_script(self, script):
        result = subprocess.run(
            ["bash", str(JOBS / script)],
            env=self.env, capture_output=True, text=True,
        )
        self.assertEqual(list(self.work.iterdir()), [], result.stderr)
        return result

    def commands(self):
        if not self.calls.exists():
            return []
        return [json.loads(line) for line in self.calls.read_text().splitlines()]

    def test_shell_syntax(self):
        for script in ("postgres_backup.sh", "backup_export.sh"):
            subprocess.run(["bash", "-n", str(JOBS / script)], check=True)

    def test_success_uploads_without_deleting_other_backups(self):
        for script in ("postgres_backup.sh", "backup_export.sh"):
            with self.subTest(script=script):
                result = self.run_script(script)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertTrue(self.upload.exists())
                aws = [c for c in self.commands() if c[0] == "aws"]
                self.assertTrue(aws)
                self.assertTrue(all(c[1:3] == ["s3", "cp"] for c in aws))
                if script == "postgres_backup.sh":
                    self.assertEqual(gzip.decompress(self.upload.read_bytes()), b"SELECT 1;\n")

    def test_failed_export_never_uploads_or_reports_success(self):
        self.env["KUBECTL_RC"] = "42"
        for script in ("postgres_backup.sh", "backup_export.sh"):
            with self.subTest(script=script):
                result = self.run_script(script)
                self.assertNotEqual(result.returncode, 0)
                self.assertFalse(any(c[0] == "aws" for c in self.commands()))
                self.assertNotIn("successfully", result.stdout)
                self.assertNotIn("backup complete", result.stdout)

    def test_failed_compression_never_uploads(self):
        self.mock("gzip", "import sys\nsys.exit(43)\n")
        result = self.run_script("postgres_backup.sh")
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(any(c[0] == "aws" for c in self.commands()))

    def test_upload_failure_is_an_error(self):
        self.env["AWS_RC"] = "44"
        for script in ("postgres_backup.sh", "backup_export.sh"):
            with self.subTest(script=script):
                result = self.run_script(script)
                self.assertNotEqual(result.returncode, 0)
                self.assertNotIn("successfully", result.stdout)
                self.assertNotIn("backup complete", result.stdout)

    def test_missing_credentials_fail_before_export(self):
        del self.env["AWS_SECRET_ACCESS_KEY"]
        for script in ("postgres_backup.sh", "backup_export.sh"):
            with self.subTest(script=script):
                result = self.run_script(script)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("ERROR: AWS_SECRET_ACCESS_KEY is not set", result.stdout)
                self.assertEqual(self.commands(), [])

    def test_file_export_preserves_argument_boundaries(self):
        self.env["CONTAINER_NAME"] = "nextcloud"
        self.env["TARGET_POD"] = ""
        self.env["POD_LABEL_SELECTOR"] = "app.kubernetes.io/name=nextcloud"
        result = self.run_script("backup_export.sh")
        self.assertEqual(result.returncode, 0, result.stderr)
        command = next(c for c in self.commands() if c[:2] == ["kubectl", "exec"])
        self.assertEqual(command[4], "discovered-pod")
        self.assertEqual(command[5:7], ["-c", "nextcloud"])
        self.assertEqual(command[-2:], ["/data with spaces", "."])


if __name__ == "__main__":
    unittest.main()
