from pathlib import Path
import tempfile
import unittest
import json
from unittest.mock import patch

from restore_check import digest, verify_tree, pin_acceptance


class RestoreCheckTests(unittest.TestCase):
    def test_acceptance_records_rewritten_snapshot_id(self):
        with patch("restore_check.subprocess.run") as run, patch(
            "restore_check.subprocess.check_output",
            return_value=json.dumps([{"id": "new", "time": "same"}]).encode(),
        ):
            self.assertEqual(pin_acceptance({"id": "old", "time": "same"}), "new")
            self.assertIn("recovery-accepted", run.call_args.args[0])

    def test_missing_pinned_snapshot_is_not_accepted(self):
        with patch("restore_check.subprocess.run"), patch(
            "restore_check.subprocess.check_output", return_value=b"[]",
        ):
            with self.assertRaises(RuntimeError):
                pin_acceptance({"id": "old", "time": "same"})
    def test_hash_comparison_catches_changed_and_missing_files(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            source = root / "source"
            target = root / "target"
            source.mkdir()
            target.mkdir()
            (source / "file").write_bytes(b"fixture")
            with self.assertRaises(RuntimeError):
                verify_tree(source, target)
            (target / "file").write_bytes(b"fixture")
            self.assertEqual(verify_tree(source, target), 1)
            self.assertEqual(digest(source / "file"), digest(target / "file"))
            (target / "file").write_bytes(b"corrupted")
            with self.assertRaises(RuntimeError):
                verify_tree(source, target)

    def test_symlinks_are_compared_without_following_them(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            source = root / "source"
            target = root / "target"
            source.mkdir()
            target.mkdir()
            (source / "link").symlink_to("/not/a/backup/file")
            (target / "link").symlink_to("/not/a/backup/file")
            self.assertEqual(verify_tree(source, target), 0)
            (target / "link").unlink()
            (target / "link").symlink_to("/different")
            with self.assertRaises(RuntimeError):
                verify_tree(source, target)


if __name__ == "__main__":
    unittest.main()
