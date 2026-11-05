#!/usr/bin/python3
"""Explicit single-node, one-minor upgrade with verified off-node recovery data."""

import argparse
from contextlib import ExitStack
from datetime import datetime, timezone
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import tarfile
import tempfile
import time


STATE = Path("/var/lib/iotropolis-backup")
MAINTENANCE_LOCK = Path("/var/lib/iotropolis-maintenance/operation.lock")
RESTIC = "/usr/local/sbin/iotropolis-restic"


def command(*args, timeout=120):
    return subprocess.check_output(args, stderr=subprocess.STDOUT, timeout=timeout)


def kube(*args):
    return json.loads(command("microk8s", "kubectl", "--request-timeout=30s", *args, "-o", "json"))


def minor(version):
    match = re.fullmatch(r"v?(1)\.(\d+)\.\d+(?:[+-][A-Za-z0-9.-]+)?", version)
    if not match:
        raise ValueError("Expected stable Kubernetes 1.x.y version")
    return int(match[2])


def target_minor(channel):
    match = re.fullmatch(r"1\.(\d+)/stable", channel)
    if not match:
        raise ValueError("An explicit 1.x/stable channel is required")
    return int(match[1])


def validate_step(current, channel):
    source, target = minor(current), target_minor(channel)
    if target not in (source, source + 1):
        raise ValueError("Only same-minor verification or one-minor forward upgrades are allowed")
    return source != target


def ready(nodes, pods, workloads):
    if len(nodes["items"]) != 1:
        raise RuntimeError("Only a single-node cluster is supported")
    conditions = {c["type"]: c["status"] for c in nodes["items"][0]["status"]["conditions"]}
    if conditions.get("Ready") != "True" or any(
        conditions.get(k) == "True" for k in ("MemoryPressure", "DiskPressure", "PIDPressure", "NetworkUnavailable")
    ):
        raise RuntimeError("Node is not healthy")
    for pod in pods["items"]:
        if pod["status"]["phase"] == "Succeeded":
            continue
        if pod["status"]["phase"] != "Running" or not any(
            c["type"] == "Ready" and c["status"] == "True"
            for c in pod["status"].get("conditions", [])
        ):
            raise RuntimeError("A workload pod is not ready")
    for obj in workloads["items"]:
        desired = (obj["status"].get("desiredNumberScheduled", 0) if obj["kind"] == "DaemonSet"
                   else obj["spec"].get("replicas", 1))
        actual = obj["status"].get("numberReady" if obj["kind"] == "DaemonSet" else "readyReplicas", 0)
        if actual != desired or obj["status"].get("observedGeneration", 0) < obj["metadata"]["generation"]:
            raise RuntimeError("A controller has not reconciled its desired replicas")


def storage():
    return {
        f"{obj['kind']}/{obj['metadata'].get('namespace', '')}/{obj['metadata']['name']}":
        {"uid": obj["metadata"]["uid"], "spec": obj["spec"]}
        for obj in kube("get", "pv,pvc", "-A")["items"]
    }


def healthy():
    nodes = kube("get", "nodes")
    ready(nodes, kube("get", "pods", "-A"), kube("get", "deployments,statefulsets,daemonsets", "-A"))
    return nodes["items"][0]["status"]["nodeInfo"]["kubeletVersion"]


def run(channel, confirmed):
    if not confirmed:
        raise ValueError("Explicit --confirm-maintenance is required")
    target_minor(channel)
    with ExitStack() as stack:
        # Match backup lock order; fail rather than interrupt an active operation.
        for path in [STATE / "job.lock", MAINTENANCE_LOCK]:
            stream = stack.enter_context(path.open("a"))
            try:
                fcntl.flock(stream, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                raise RuntimeError("Backup, restore, deployment or another upgrade is busy; retry after it completes") from None
        if (STATE / "paused.json").exists():
            raise RuntimeError("Unresolved backup pause journal")
        current = healthy()
        if not validate_step(current, channel):
            tracking = command("snap", "list", "microk8s").decode().splitlines()[1].split()[3]
            if tracking != channel:
                raise RuntimeError("Version already matches but snap tracking differs; review manually")
            print("Already on the requested healthy minor; no refresh performed", flush=True)
            return
        success = json.loads((STATE / "last-success.json").read_text())
        age = (datetime.now(timezone.utc) - datetime.fromisoformat(success["completed_utc"])).total_seconds()
        if not 0 <= age < 86400:
            raise RuntimeError("A successful application backup less than 24h old is required")
        acceptance = json.loads((STATE / "last-restore-check.json").read_text())
        if (acceptance.get("full_file_tree") is not True or acceptance.get("verified_files", 0) < 1
                or acceptance.get("postgresql_tables", 0) < 1):
            raise RuntimeError("Successful full application recovery acceptance is required")
        accepted = json.loads(command(RESTIC, "snapshots", acceptance["snapshot"], "--json"))
        if len(accepted) != 1 or "production" not in accepted[0].get("tags", []):
            raise RuntimeError("Accepted recovery snapshot is not available in S3")
        before = storage()
        root = STATE / "cluster-upgrades"
        root.mkdir(mode=0o700, exist_ok=True)
        work = Path(tempfile.mkdtemp(prefix=datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ-"), dir=root))
        (work / "before.json").write_text(json.dumps({"version": current, "channel": channel, "storage": before}))
        command("microk8s", "dbctl", "backup", "-o", str(work / "datastore.tar.gz"), timeout=300)
        if (work / "datastore.tar.gz").stat().st_size == 0:
            raise RuntimeError("Empty datastore backup")
        with tarfile.open(work / "configuration.tar.gz", "w:gz") as archive:
            for name in ("args", "certs", "credentials"):
                archive.add(Path("/var/snap/microk8s/current") / name, arcname=name)
        result = command(RESTIC, "backup", "--json", "--tag", "cluster-upgrade", str(work), timeout=900)
        summaries = [r for line in result.splitlines() if (r := json.loads(line)).get("message_type") == "summary"]
        if len(summaries) != 1 or not summaries[0].get("snapshot_id"):
            raise RuntimeError("Cluster backup has no snapshot receipt")
        snapshot = summaries[0]["snapshot_id"]
        # Download each archived file before touching the snap; byte-for-byte proof off-node.
        for source in work.iterdir():
            restored = command(RESTIC, "dump", snapshot, str(source), timeout=900)
            if hashlib.sha256(restored).digest() != hashlib.sha256(source.read_bytes()).digest():
                raise RuntimeError("Off-node cluster backup verification failed")
        (work / "off-node.json").write_text(json.dumps({"snapshot": snapshot}))
        print("Fresh datastore and configuration encrypted in S3 and byte-verified; refreshing snap", flush=True)
        command("snap", "refresh", "microk8s", f"--channel={channel}", timeout=900)
        command("microk8s", "status", "--wait-ready", timeout=600)
        deadline = time.monotonic() + 900
        while True:
            try:
                version = healthy()
                if minor(version) != target_minor(channel):
                    raise RuntimeError("Node has not reached the requested version")
                if storage() != before:
                    raise RuntimeError("PV/PVC identities or specifications changed")
                break
            except (subprocess.SubprocessError, RuntimeError) as error:
                if time.monotonic() >= deadline:
                    raise RuntimeError("Post-upgrade checks failed; inspect private log, no automatic downgrade") from error
                time.sleep(15)
        receipt = {"completed_utc": datetime.now(timezone.utc).isoformat(),
                   "from": current, "to": version, "channel": channel, "cluster_snapshot": snapshot}
        (root / "last-success.json").write_text(json.dumps(receipt))
        print(f"Upgrade accepted: {current} -> {version}; workloads ready, PV/PVCs unchanged", flush=True)


if __name__ == "__main__":
    os.umask(0o077)
    parser = argparse.ArgumentParser()
    parser.add_argument("--channel", required=True)
    parser.add_argument("--confirm-maintenance", action="store_true")
    args = parser.parse_args()
    run(args.channel, args.confirm_maintenance)
