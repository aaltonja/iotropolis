import json
from pathlib import Path
import re
import unittest
from urllib.parse import parse_qs, urlparse


ROOT = Path(__file__).resolve().parents[2]


class MicroK8sRenovateTests(unittest.TestCase):
    def setUp(self):
        self.config = json.loads((ROOT / ".github/renovate.json").read_text())
        self.manager = next(m for m in self.config["customManagers"]
                            if m.get("depNameTemplate") == "microk8s")

    def test_extracts_only_explicit_stable_track_and_preserves_channel_suffix(self):
        pattern = re.compile(self.manager["matchStrings"][0].replace(
            "(?<currentValue>", "(?P<currentValue>"
        ))
        current = (ROOT / "os/ansible/group_vars/all/vars.yml").read_text()
        self.assertIsNotNone(pattern.search(current))
        for value in ("1.36", "1.37", "2.0"):
            line = f'microk8s_channel: "{value}/stable"'
            self.assertEqual(pattern.search(line)["currentValue"], value)
        for channel in ("latest/stable", "1.37/edge", "1.37/candidate", "1.37-strict/stable"):
            self.assertIsNone(pattern.search(f'microk8s_channel: "{channel}"'))

    def test_minor_and_major_are_not_restricted_or_auto_merged(self):
        rule = next(r for r in self.config["packageRules"]
                    if r.get("matchPackageNames") == ["microk8s"])
        self.assertEqual(rule["schedule"], ["at any time"])
        self.assertIs(rule["automerge"], False)
        self.assertNotIn("allowedVersions", rule)
        self.assertNotIn("matchUpdateTypes", rule)
        self.assertIn("manual-maintenance", rule["labels"])
        self.assertIn("major", self.manager["versioningTemplate"])
        self.assertIn("minor", self.manager["versioningTemplate"])
        self.assertNotIn("patch", self.manager["versioningTemplate"])

    def test_datasource_uses_official_stable_api_with_arm64_headers(self):
        source = self.config["customDatasources"]["microk8s-stable"]
        self.assertEqual(source["defaultRegistryUrlTemplate"],
                         "https://api.snapcraft.io/api/v1/snaps/details/microk8s?channel=stable&architecture=arm64")
        host = next(h for h in self.config["hostRules"]
                    if h["matchHost"] == "https://api.snapcraft.io/")
        self.assertEqual(host["headers"]["X-Ubuntu-Architecture"], "arm64")
        self.assertEqual(host["headers"]["X-Ubuntu-Series"], "16")
        self.assertTrue(all(name.startswith("X-") for name in host["headers"]))

    def test_http_cache_url_is_partitioned_by_requested_architecture(self):
        source = self.config["customDatasources"]["microk8s-stable"]
        url = source["defaultRegistryUrlTemplate"]
        query = parse_qs(urlparse(url).query)
        host = next(h for h in self.config["hostRules"]
                    if h["matchHost"] == "https://api.snapcraft.io/")
        self.assertEqual(query["channel"], ["stable"])
        self.assertEqual(query["architecture"],
                         [host["headers"]["X-Ubuntu-Architecture"]])
        self.assertNotEqual(url, url.replace("architecture=arm64", "architecture=amd64"))
        transform = source["transformTemplates"][0]
        self.assertIn("'arm64' in $.architecture", transform)
        self.assertIn("$.channel = 'stable'", transform)
        self.assertIn("$.confinement = 'classic'", transform)
