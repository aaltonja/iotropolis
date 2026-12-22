import argparse
import datetime
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

import collect
import review


class CollectorTests(unittest.TestCase):
    def test_events_exclude_free_text_unknown_reasons_and_old_events(self):
        now = datetime.datetime.now(datetime.timezone.utc)
        recent = now.isoformat()
        event = {
            "metadata": {"namespace": "test", "creationTimestamp": recent, "annotations": {"secret": "TOKEN"}},
            "type": "Warning", "reason": "FailedMount", "message": "TOKEN",
            "involvedObject": {"kind": "Pod", "name": "app", "fieldPath": "TOKEN"},
            "count": 2, "lastTimestamp": recent,
        }
        unknown = dict(event, reason="TOKEN")
        within_week = dict(event, lastTimestamp=(now - datetime.timedelta(hours=25)).isoformat())
        old = dict(event, lastTimestamp=(now - datetime.timedelta(hours=169)).isoformat())
        normal = dict(event, type="Normal")
        result = collect.events({"items": [event, unknown, within_week, old, normal]}, now)
        self.assertEqual(result["window_hours"], 168)
        self.assertEqual(result["available_count"], 3)
        self.assertEqual(result["items"][1]["reason"], "Other")
        self.assertNotIn("TOKEN", json.dumps(result))
        result = collect.events({"items": [event] * 201}, now)
        self.assertTrue(result["truncated"])
        self.assertEqual(len(result["items"]), 200)

    def test_prometheus_includes_weekly_load_and_restart_trends(self):
        self.assertIn("[7d:15m]", collect.QUERIES["cpu_busy_7d_average_percent"])
        self.assertIn("[7d:15m]", collect.QUERIES["memory_used_7d_average_percent"])
        self.assertIn("[7d]", collect.QUERIES["container_restarts_7d"])
        self.assertIn("[7d]", collect.QUERIES["root_disk_free_in_7d_bytes"])

    def test_workloads_and_pvcs_exclude_messages_templates_and_volume_details(self):
        item = {
            "kind": "Deployment", "metadata": {"namespace": "test", "name": "app", "generation": 2},
            "spec": {
                "replicas": 2, "template": {"secret": "TOKEN"}, "volumeName": "TOKEN",
                "resources": {"requests": {"storage": "1Gi"}},
            },
            "status": {
                "readyReplicas": 1, "message": "TOKEN", "phase": "Bound",
                "conditions": [{"type": "Available", "status": "False", "message": "TOKEN"}],
            },
        }
        self.assertEqual(collect.workloads({"items": [item]})[0]["status"]["readyReplicas"], 1)
        self.assertEqual(collect.volumes({"items": [item]})[0]["requested_storage"], "1Gi")
        self.assertNotIn("TOKEN", json.dumps(collect.workloads({"items": [item]})))
        self.assertNotIn("TOKEN", json.dumps(collect.volumes({"items": [item]})))

    def test_node_health_preserves_capacity_pressure_and_versions_only(self):
        result = collect.nodes({"items": [{
            "metadata": {"name": "pi", "annotations": {"token": "TOKEN"}},
            "status": {
                "capacity": {"cpu": "4", "memory": "8Gi"},
                "allocatable": {"cpu": "4", "memory": "7Gi"},
                "conditions": [{
                    "type": "DiskPressure", "status": "True", "message": "TOKEN",
                }],
                "nodeInfo": {"kubeletVersion": "v1.35.0", "machineID": "TOKEN"},
            },
        }]})
        self.assertEqual(result[0]["capacity"]["memory"], "8Gi")
        self.assertEqual(result[0]["conditions"], [{"type": "DiskPressure", "status": "True"}])
        self.assertEqual(result[0]["versions"]["kubeletVersion"], "v1.35.0")
        self.assertNotIn("TOKEN", json.dumps(result))

    def test_pods_exclude_secrets_logs_and_messages(self):
        data = {"items": [{
            "metadata": {"namespace": "test", "name": "pod", "annotations": {"secret": "TOKEN"}},
            "spec": {
                "nodeName": "pi",
                "containers": [{
                    "name": "app", "image": "app:1", "env": [{"value": "TOKEN"}],
                    "resources": {"requests": {"memory": "32Mi"}},
                }],
                "volumes": [{"secret": {"secretName": "TOKEN"}}],
            },
            "status": {
                "phase": "Pending", "message": "TOKEN",
                "containerStatuses": [{
                    "name": "app", "ready": False, "restartCount": 3,
                    "state": {"waiting": {"reason": "CrashLoopBackOff", "message": "TOKEN"}},
                    "lastState": {"terminated": {"reason": "OOMKilled", "message": "TOKEN"}},
                }],
            },
        }]}
        result = collect.pods(data)
        self.assertNotIn("TOKEN", json.dumps(result))
        self.assertEqual(result[0]["containers"][0]["last_termination_reason"], "OOMKilled")
        self.assertEqual(result[0]["containers"][0]["restarts"], 3)

    def test_prometheus_filters_labels_and_rejects_missing_nonfinite_data(self):
        data = {"status": "success", "data": {"resultType": "vector", "result": [{
            "metric": {"namespace": "test", "secret": "TOKEN"}, "value": [123, "0"],
        }]}}
        self.assertEqual(collect.prometheus(data)[0]["labels"], {"namespace": "test"})
        data["data"]["result"][0]["value"][1] = "NaN"
        with self.assertRaises(ValueError):
            collect.prometheus(data)
        data["data"]["result"] = []
        with self.assertRaises(ValueError):
            collect.prometheus(data)

    def test_partial_snapshot_is_explicit_and_never_contains_command_output(self):
        failure = subprocess.CalledProcessError(1, "kubectl", stderr="TOKEN")
        with patch.object(collect, "command_json", side_effect=failure):
            snapshot = collect.collect("http:prometheus-server:80")
        self.assertIn("nodes", snapshot["errors"])
        self.assertIn("pods", snapshot["errors"])
        self.assertIn("host_disk", snapshot["sections"])
        self.assertNotIn("TOKEN", json.dumps(snapshot))
        self.assertIn("sum(1 - up)", collect.QUERIES.values())

    def test_collector_uses_structured_reads_only_and_wires_new_sections(self):
        def respond(arguments):
            if "--raw" in arguments:
                return {"status": "success", "data": {"resultType": "vector", "result": [{
                    "metric": {}, "value": [123, "1"],
                }]}}
            return {"items": []}

        with patch.object(collect, "command_json", side_effect=respond) as reader, patch.object(
            collect.Path, "read_text", return_value="40000"
        ):
            snapshot = collect.collect("http:prometheus-server:80")
        self.assertEqual(snapshot["errors"], {})
        self.assertEqual(snapshot["sections"]["warning_events"]["items"], [])
        self.assertEqual(snapshot["sections"]["workloads"], [])
        self.assertEqual(snapshot["sections"]["persistent_volume_claims"], [])
        for call in reader.call_args_list:
            self.assertEqual(call.args[0][3], "get")
            self.assertNotIn("logs", call.args[0])


class ReviewerTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.root = Path(self.temporary.name)
        self.snapshot = {
            "schema_version": 1,
            "collected_at": datetime.datetime.now(datetime.timezone.utc).isoformat(),
            "sections": {"pods": []},
            "errors": {},
        }
        self.report = {
            "summary": "Healthy",
            "findings": [],
            "proposal": None,
            "maintenance": {"priority_actions": [], "follow_up": []},
        }
        self.commands = []
        self.agent_environments = []
        self.open_prs = []
        self.propose = False
        self.agent_context = {}
        self.agent_calls = 0
        self.missing_report_attempts = 0
        self.agent_response = "Review done"
        self.agent_prompts = []

    def tearDown(self):
        self.temporary.cleanup()

    def fake_run(self, arguments, cwd=None, env=None, timeout=120):
        self.commands.append(arguments)
        if arguments[:3] == ["gh", "pr", "list"]:
            return json.dumps(self.open_prs)
        if arguments[:2] == ["git", "clone"]:
            checkout = Path(arguments[-1])
            checkout.mkdir()
            files = {
                review.PROFILE: "trusted agent",
                "README.md": "docs\n",
                "iac/k8s/terraform/modules/prometheus/helm.tf": "old config\n",
                "os/ansible/group_vars/all/vault.yml": "DO-NOT-COPY",
                ".mcp.json": "DO-NOT-COPY",
            }
            for name, content in files.items():
                path = checkout / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(content)
            return ""
        if arguments[:2] == ["git", "ls-files"]:
            return "\0".join(str(path.relative_to(cwd)) for path in cwd.rglob("*") if path.is_file()) + "\0"
        if arguments[0] == "/opt/node-observer/copilot/copilot":
            self.agent_environments.append(env)
            self.agent_calls += 1
            self.agent_prompts.append(arguments[-1])
            self.assertFalse((cwd / ".mcp.json").exists())
            self.assertFalse((cwd / "os/ansible/group_vars/all/vault.yml").exists())
            self.assertIn("--available-tools", arguments)
            self.assertEqual(arguments[arguments.index("--model") + 1], "auto")
            self.assertIn("apply_patch", arguments)
            for name in ("previous-reports", "pr-follow-up", "repository"):
                self.assertTrue((cwd / "context" / f"{name}.json").is_file())
                self.agent_context[name] = json.loads((cwd / "context" / f"{name}.json").read_text())
            self.assertEqual(arguments[arguments.index("--deny-tool") + 1], "shell")
            if self.propose:
                (cwd / "README.md").write_text("updated docs\n")
                (cwd / "iac/k8s/terraform/modules/prometheus/helm.tf").write_text("new config\n")
            if self.report is not None and self.agent_calls > self.missing_report_attempts:
                (cwd / "report.json").write_text(json.dumps(self.report))
            return self.agent_response
        if arguments[:3] == ["gh", "pr", "create"]:
            return "https://github.com/aaltonja/iotropolis/pull/1\n"
        return ""

    def execute(self):
        snapshot_path = self.root / "snapshot.json"
        snapshot_path.write_text(json.dumps(self.snapshot))
        credentials = self.root / "credentials"
        credentials.mkdir()
        (credentials / "github-token").write_text("github-test-token")
        (credentials / "copilot-token").write_text("copilot-test-token")
        arguments = argparse.Namespace(
            snapshot=snapshot_path, state=self.root / "state",
            repository="aaltonja/iotropolis", base_branch="main", model="auto",
        )
        with patch.dict(os.environ, {
            "CREDENTIALS_DIRECTORY": str(credentials), "GH_TOKEN": "inherited-token",
        }), patch.object(review, "run", side_effect=self.fake_run):
            review.review(arguments)

    def proposal(self):
        self.propose = True
        self.report = {
            "summary": "Resource issue",
            "findings": [{
                "id": "resource-issue", "severity": "warning", "observation": "Observed restarts",
                "recommendation": "Tune resources", "evidence": ["pods"],
            }],
            "proposal": {
                "title": "Tune resources", "body": "Evidence and rollback",
                "finding_ids": ["resource-issue"],
            },
            "maintenance": {"priority_actions": ["Review resources"], "follow_up": []},
        }

    def test_missing_report_fails_with_pointer_to_agent_response(self):
        self.report = None
        with self.assertRaisesRegex(ValueError, "did not write report.json.*agent-response.txt"):
            self.execute()
        self.assertEqual(self.agent_calls, 2)
        self.assertIn("explicitly permitted to write report.json", self.agent_prompts[-1])
        output = next((self.root / "state/reports").iterdir())
        self.assertTrue((output / "agent-repair-response.txt").is_file())

    def test_missing_report_recovery_succeeds_after_one_repair_pass(self):
        self.missing_report_attempts = 1
        self.execute()
        self.assertEqual(self.agent_calls, 2)
        saved = next((self.root / "state/reports").glob("*/report.json"))
        self.assertEqual(json.loads(saved.read_text()), self.report)

    def test_strict_json_response_is_saved_when_file_write_is_omitted(self):
        self.report = None
        self.agent_response = json.dumps({
            "summary": "Healthy",
            "findings": [],
            "proposal": None,
            "maintenance": {"priority_actions": [], "follow_up": []},
        })
        self.execute()
        self.assertEqual(self.agent_calls, 1)
        saved = next((self.root / "state/reports").glob("*/report.json"))
        self.assertEqual(json.loads(saved.read_text())["summary"], "Healthy")

    def test_agent_retries_transient_connection_failure_once_then_succeeds(self):
        error = subprocess.CalledProcessError(
            1, [review.COPILOT_COMMAND], stderr="Copilot connection timed out"
        )
        with patch.object(review, "run", side_effect=[error, "Review done"]) as runner, patch.object(
            review.time, "sleep"
        ) as sleep:
            result = review.run_agent(["copilot"], self.root, {}, timeout=30)
        self.assertEqual(result, "Review done")
        self.assertEqual(runner.call_count, 2)
        sleep.assert_called_once_with(5)

    def test_agent_does_not_retry_authentication_or_model_errors(self):
        for detail, category in (
            ("401 Bad credentials", "copilot_auth"),
            ('Model "example" is not available', "copilot_model"),
        ):
            error = subprocess.CalledProcessError(
                1, [review.COPILOT_COMMAND], stderr=detail
            )
            self.assertEqual(review.failure_category(error), category)
            with patch.object(review, "run", side_effect=error) as runner, patch.object(
                review.time, "sleep"
            ) as sleep:
                with self.assertRaises(subprocess.CalledProcessError):
                    review.run_agent(["copilot"], self.root, {}, timeout=30)
            runner.assert_called_once()
            sleep.assert_not_called()

    def test_transient_agent_failure_stops_after_bounded_attempts(self):
        error = subprocess.CalledProcessError(
            1, [review.COPILOT_COMMAND], stderr="HTTP 503"
        )
        with patch.object(review, "run", side_effect=error) as runner, patch.object(
            review.time, "sleep"
        ) as sleep:
            with self.assertRaises(subprocess.CalledProcessError):
                review.run_agent(["copilot"], self.root, {}, timeout=30)
        self.assertEqual(runner.call_count, 3)
        self.assertEqual([call.args[0] for call in sleep.call_args_list], [5, 15])
        self.assertEqual(review.failure_category(error), "copilot_transient")

    def test_agent_retry_restores_original_workspace_before_reusing_it(self):
        workspace = self.root / "workspace"
        context = workspace / "context"
        context.mkdir(parents=True)
        (workspace / "README.md").write_text("original")
        (context / "snapshot.json").write_text("original context")
        error = subprocess.CalledProcessError(
            1, [review.COPILOT_COMMAND], stderr="connection reset"
        )
        attempts = 0

        def fake_run(*args, **kwargs):
            nonlocal attempts
            attempts += 1
            if attempts == 1:
                (workspace / "README.md").write_text("partial edit")
                (context / "snapshot.json").write_text("modified context")
                (workspace / "report.json").write_text("partial report")
                (workspace / "unexpected.txt").write_text("partial output")
                raise error
            self.assertEqual((workspace / "README.md").read_text(), "original")
            self.assertEqual((context / "snapshot.json").read_text(), "original context")
            self.assertFalse((workspace / "report.json").exists())
            self.assertFalse((workspace / "unexpected.txt").exists())
            return "Review done"

        with patch.object(review, "run", side_effect=fake_run), patch.object(
            review.time, "sleep"
        ):
            result = review.run_agent(["copilot"], workspace, {}, timeout=30)
        self.assertEqual(result, "Review done")

    def test_prior_findings_require_current_evidence_and_complete_follow_up(self):
        previous = [{"report": {"findings": [{"id": "restarts"}]}}]
        with self.assertRaisesRegex(ValueError, "every prior finding"):
            review.validate_report(self.report, self.snapshot, previous)
        item = {
            "finding_id": "restarts", "status": "resolved",
            "assessment": "No recent restarts", "evidence": [],
        }
        self.report["maintenance"]["follow_up"] = [item]
        with self.assertRaisesRegex(ValueError, "require current evidence"):
            review.validate_report(self.report, self.snapshot, previous)
        item["evidence"] = ["pods"]
        review.validate_report(self.report, self.snapshot, previous)
        item["status"] = "unknown"
        item["evidence"] = []
        review.validate_report(self.report, self.snapshot, previous)
        item["finding_id"] = "invented"
        with self.assertRaisesRegex(ValueError, "unique prior finding"):
            review.validate_report(self.report, self.snapshot, previous)

    def test_missing_prior_follow_up_is_saved_as_unknown_and_flagged(self):
        old = self.root / "state/reports/20261007T180154606588Z"
        old.mkdir(parents=True)
        prior = {
            "summary": "Historical issues",
            "findings": [
                {"id": "restarts"},
                {"id": "disk-warning"},
            ],
        }
        (old / "report.json").write_text(json.dumps(prior))
        self.report["maintenance"]["follow_up"] = [{
            "finding_id": "restarts", "status": "unknown", "evidence": [],
            "assessment": "Current evidence cannot establish whether this is resolved.",
        }]

        self.execute()

        saved = sorted((self.root / "state/reports").glob("*/report.json"))[-1]
        report = json.loads(saved.read_text())
        omitted = next(
            item for item in report["maintenance"]["follow_up"]
            if item["finding_id"] == "disk-warning"
        )
        self.assertEqual(omitted["status"], "unknown")
        self.assertEqual(omitted["evidence"], [])
        self.assertIn("omitted required prior-finding follow-ups", report["summary"])
        self.assertIn("disk-warning", report["maintenance"]["priority_actions"][-1])

    def test_duplicate_and_unknown_prior_follow_ups_are_dropped_and_flagged(self):
        previous = [
            {"report": {"findings": [{"id": "restarts"}, {"id": "disk-warning"}]}},
        ]
        self.report["maintenance"]["follow_up"] = [
            {
                "finding_id": "restarts", "status": "unknown",
                "assessment": "Current evidence is inconclusive.", "evidence": [],
            },
            {
                "finding_id": "restarts", "status": "unknown",
                "assessment": "Duplicate assessment.", "evidence": [],
            },
            {
                "finding_id": "invented", "status": "unknown",
                "assessment": "This was not a prior finding.", "evidence": [],
            },
        ]

        review.complete_missing_follow_up(self.report, previous)

        follow_up = self.report["maintenance"]["follow_up"]
        self.assertEqual(
            [item["finding_id"] for item in follow_up],
            ["restarts", "disk-warning"],
        )
        self.assertIn("Duplicate or unknown prior-finding follow-ups", self.report["summary"])
        self.assertIn("omitted required prior-finding follow-ups", self.report["summary"])
        self.assertTrue(any(
            "duplicate or unknown" in action
            for action in self.report["maintenance"]["priority_actions"]
        ))
        review.validate_report(self.report, self.snapshot, previous)

    def test_review_passes_legacy_findings_to_agent_and_persists_maintenance_digest(self):
        old = self.root / "state/reports/20261007T180154606588Z"
        old.mkdir(parents=True)
        prior = {
            "summary": "Historical restarts",
            "findings": [{
                "id": "restarts", "severity": "warning", "observation": "100 lifetime restarts",
                "recommendation": "Check recent churn", "evidence": ["pods"],
            }],
            "proposal": None,
        }
        (old / "report.json").write_text(json.dumps(prior))
        self.report["maintenance"]["follow_up"] = [{
            "finding_id": "restarts", "status": "unknown", "evidence": [],
            "assessment": "Need the recent restart metric; lifetime total alone is insufficient",
        }]
        self.execute()
        self.assertEqual(self.agent_context["previous-reports"][0]["report"], prior)
        self.assertEqual(self.agent_context["pr-follow-up"], [])
        saved = sorted((self.root / "state/reports").glob("*/report.json"))[-1]
        self.assertEqual(json.loads(saved.read_text())["maintenance"], self.report["maintenance"])
        self.assertTrue((saved.parent / "repository.json").exists())

    def test_previous_reports_support_legacy_reports_and_track_pr_state(self):
        output = self.root / "reports/20261007T182012409687Z"
        output.mkdir(parents=True)
        (output / "report.json").write_text(json.dumps(self.report))
        url = "https://github.com/aaltonja/iotropolis/pull/1"
        (output / "pr-url.txt").write_text(url)
        previous = review.previous_reports(self.root)
        self.assertIsNone(previous[0]["repository"])
        with patch.object(review, "run", return_value=json.dumps({
            "state": "MERGED", "mergeCommit": {"oid": "abc"},
        })) as runner:
            result = review.pr_follow_up(previous, "aaltonja/iotropolis", {})
        self.assertEqual(result[0]["state"], "MERGED")
        self.assertEqual(runner.call_args.args[0][3], "1")
        previous[0]["pr_url"] = "https://github.com/other/repo/pull/1"
        with self.assertRaisesRegex(ValueError, "does not belong"):
            review.pr_follow_up(previous, "aaltonja/iotropolis", {})

    def test_healthy_run_saves_report_without_git_push(self):
        with patch.dict(os.environ, {"INVOCATION_ID": "c" * 32}):
            self.execute()
        receipt = self.root / "state/outcomes" / ("c" * 32 + ".json")
        self.assertEqual(json.loads(receipt.read_text()), {
            "finding_count": 0, "partial": False, "pr_url": None,
        })
        self.assertFalse(any(command[:2] == ["git", "push"] for command in self.commands))
        self.assertEqual(len(list((self.root / "state/reports").glob("*/report.json"))), 1)
        self.assertNotIn("GH_TOKEN", self.agent_environments[0])
        self.assertNotIn("CREDENTIALS_DIRECTORY", self.agent_environments[0])
        self.assertEqual(self.agent_environments[0]["COPILOT_GITHUB_TOKEN"], "copilot-test-token")

    def test_evidence_backed_changes_publish_exactly_one_draft_without_merge_or_apply(self):
        self.proposal()
        self.execute()
        create = [command for command in self.commands if command[:3] == ["gh", "pr", "create"]]
        self.assertEqual(len(create), 1)
        self.assertIn("--draft", create[0])
        self.assertTrue(any(command[:3] == ["git", "diff", "--check"] for command in self.commands))
        self.assertFalse(any("merge" in command or "apply" in command for command in self.commands))
        commit = next(command for command in self.commands if "commit" in command)
        self.assertIn("Co-authored-by: Copilot", commit[-1])

    def test_partial_snapshot_blocks_publication_even_if_agent_proposes(self):
        self.proposal()
        self.snapshot["errors"] = {"cpu": "ValueError"}
        with self.assertRaisesRegex(ValueError, "Automatic PR blocked"):
            self.execute()
        self.assertFalse(any(command[:2] == ["git", "push"] for command in self.commands))

    def test_existing_observer_pr_blocks_second_proposal(self):
        self.proposal()
        self.open_prs = [{"headRefName": "node-observer/previous", "url": "test", "title": "test"}]
        with self.assertRaisesRegex(ValueError, "existing observer PR"):
            self.execute()

    def test_stale_snapshot_fails_before_network_access(self):
        self.snapshot["collected_at"] = (
            datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(hours=1)
        ).isoformat()
        with self.assertRaisesRegex(ValueError, "not fresh"):
            self.execute()
        self.assertEqual(self.commands, [])

    def test_invalid_evidence_is_rejected(self):
        self.proposal()
        self.report["findings"][0]["evidence"] = ["invented"]
        with self.assertRaisesRegex(ValueError, "missing snapshot evidence"):
            review.validate_report(self.report, self.snapshot)

    def test_proposal_without_a_documentation_update_is_rejected(self):
        self.proposal()
        original = self.fake_run

        def without_docs(arguments, cwd=None, env=None, timeout=120):
            result = original(arguments, cwd, env, timeout)
            if arguments[0] == "/opt/node-observer/copilot/copilot":
                (cwd / "README.md").write_text("docs\n")
            return result

        with patch.object(self, "fake_run", side_effect=without_docs):
            with self.assertRaisesRegex(ValueError, "README update"):
                self.execute()

    def test_report_cannot_claim_a_proposal_without_changes(self):
        self.proposal()
        self.propose = False
        with self.assertRaisesRegex(ValueError, "both exist"):
            self.execute()

    def test_truncated_pr_list_stops_before_clone_or_model(self):
        self.open_prs = [{"headRefName": "other", "title": "test", "url": "test"}] * 100
        with self.assertRaisesRegex(ValueError, "truncated"):
            self.execute()
        self.assertEqual(len(self.commands), 1)

    def test_real_git_commit_and_push_with_mocked_model_and_github(self):
        self.proposal()
        remote = self.root / "remote.git"
        seed = self.root / "seed"
        subprocess.run(["git", "init", "--bare", str(remote)], check=True, capture_output=True)
        subprocess.run(["git", "clone", str(remote), str(seed)], check=True, capture_output=True)
        (seed / ".github/agents").mkdir(parents=True)
        (seed / review.PROFILE).write_text("trusted agent\n")
        (seed / "README.md").write_text("docs\n")
        (seed / "iac/k8s/terraform/modules/prometheus").mkdir(parents=True)
        (seed / "iac/k8s/terraform/modules/prometheus/helm.tf").write_text("old config\n")
        subprocess.run(["git", "-C", str(seed), "add", "."], check=True, capture_output=True)
        subprocess.run([
            "git", "-C", str(seed), "-c", "user.name=Test", "-c", "user.email=test@example.invalid",
            "commit", "-m", "Fixture",
        ], check=True, capture_output=True)
        subprocess.run(["git", "-C", str(seed), "branch", "-M", "main"], check=True, capture_output=True)
        subprocess.run(["git", "-C", str(seed), "push", "origin", "main"], check=True, capture_output=True)
        original = self.fake_run
        actual_run = review.run

        def local_git(arguments, cwd=None, env=None, timeout=120):
            if arguments[:2] == ["git", "clone"]:
                arguments = arguments[:-2] + [str(remote), arguments[-1]]
                return actual_run(arguments, cwd, env, timeout)
            if arguments[0] == "git":
                return actual_run(arguments, cwd, env, timeout)
            return original(arguments, cwd, env, timeout)

        with patch.object(self, "fake_run", side_effect=local_git):
            self.execute()
        branches = subprocess.run([
            "git", "--git-dir", str(remote), "for-each-ref", "--format=%(refname)", "refs/heads/",
        ], check=True, capture_output=True, text=True).stdout.splitlines()
        self.assertEqual(len([branch for branch in branches if "node-observer/" in branch]), 1)

    def test_unexpected_files_symlinks_and_readonly_edits_are_rejected(self):
        baseline = {review.PROFILE: b"profile", "README.md": b"docs"}
        workspace = self.root / "workspace"
        for name, value in baseline.items():
            path = workspace / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(value)
        unexpected = workspace / "new.tf"
        unexpected.write_text("new")
        with self.assertRaisesRegex(ValueError, "Unexpected"):
            review.changed_files(workspace, baseline)
        unexpected.unlink()
        (workspace / "README.md").unlink()
        (workspace / "README.md").symlink_to(self.root / "snapshot.json")
        with self.assertRaisesRegex(ValueError, "Symlinks"):
            review.changed_files(workspace, baseline)
        (workspace / "README.md").unlink()
        (workspace / "README.md").write_bytes(b"docs")
        (workspace / review.PROFILE).write_text("modified")
        with self.assertRaisesRegex(ValueError, "not allowed"):
            review.changed_files(workspace, baseline)

    def test_failure_exits_cleanly_without_traceback(self):
        argv = ["review.py", "--snapshot", "missing.json", "--state", str(self.root / "state")]
        invocation = "d" * 32
        with patch.dict(os.environ, {"INVOCATION_ID": invocation}), patch.object(
            sys, "argv", argv
        ), patch.object(
            review, "review", side_effect=ValueError("merge setup first")
        ), patch("sys.stderr", new_callable=io.StringIO) as stderr:
            with self.assertRaises(SystemExit) as exit_status:
                review.main()
        self.assertEqual(exit_status.exception.code, 1)
        self.assertIn("review failed: ValueError: merge setup first", stderr.getvalue())
        receipt = self.root / "state/outcomes" / f"{invocation}.json"
        self.assertEqual(json.loads(receipt.read_text()), {"failure_category": "review_failed"})

    def test_secret_and_observer_configuration_are_not_editable(self):
        for path in (
            "os/ansible/group_vars/all/vault.yml", ".github/workflows/security-scan.yml",
            "os/ansible/group_vars/all/vars.yml", "os/ansible/roles/node_observer/tasks/main.yml",
            "iac/k8s/terraform/env.tfvars", "iotropolis.yaml",
        ):
            self.assertFalse(review.editable(path), path)


if __name__ == "__main__":
    unittest.main()
