#!/usr/bin/python3
import hashlib
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import shutil
import signal
import sqlite3
import subprocess
import tempfile
from urllib.parse import quote
import uuid

from backup import STATE, STAGING, RESTIC, atomic_json, interrupted, kube, locked


def pin_acceptance(snapshot):
    subprocess.run([RESTIC, "tag", "--add", "recovery-accepted", snapshot["id"]], check=True)
    pinned = json.loads(subprocess.check_output([
        RESTIC, "snapshots", "--json", "--tag", "production,recovery-accepted",
        "--host", "ubuntu-pi5", "--path", str(STAGING),
    ]))
    matches = [s for s in pinned if s["time"] == snapshot["time"]]
    if len(matches) != 1:
        raise RuntimeError("Cannot identify the pinned recovery snapshot after tag rewrite")
    return matches[0]["id"]


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def verify_tree(source, restored):
    count = 0
    for path in source.rglob("*"):
        target = restored / path.relative_to(source)
        if path.is_symlink():
            if not target.is_symlink() or os.readlink(path) != os.readlink(target):
                raise RuntimeError("Restored symbolic link mismatch")
        elif path.is_file():
            if not target.is_file() or target.is_symlink() or digest(path) != digest(target):
                raise RuntimeError("Restored file hash mismatch")
            count += 1
        elif path.is_dir() and not target.is_dir():
            raise RuntimeError("Restored directory missing")
    return count


def create(document):
    subprocess.run(
        ["microk8s", "kubectl", "create", "-f", "-"],
        input=json.dumps(document).encode(), check=True, stdout=subprocess.DEVNULL,
    )


def check_database(dump, log):
    namespace = "iotropolis-restore-" + uuid.uuid4().hex[:8]
    create({"apiVersion": "v1", "kind": "Namespace", "metadata": {"name": namespace}})
    try:
        create({
            "apiVersion": "networking.k8s.io/v1", "kind": "NetworkPolicy",
            "metadata": {"name": "deny-all", "namespace": namespace},
            "spec": {"podSelector": {}, "policyTypes": ["Ingress", "Egress"]},
        })
        create({
            "apiVersion": "v1", "kind": "Pod",
            "metadata": {"name": "postgres", "namespace": namespace},
            "spec": {
                "automountServiceAccountToken": False, "restartPolicy": "Never",
                "securityContext": {"runAsUser": 999, "runAsGroup": 999,
                                    "runAsNonRoot": True, "fsGroup": 999},
                "containers": [{
                    "name": "postgres", "image": "postgres:17",
                    "args": ["postgres", "-c", "listen_addresses="],
                    "env": [{"name": "POSTGRES_HOST_AUTH_METHOD", "value": "trust"},
                            {"name": "PGDATA", "value": "/var/lib/postgresql/data/pgdata"}],
                    "securityContext": {"allowPrivilegeEscalation": False,
                                        "capabilities": {"drop": ["ALL"]}},
                    "resources": {"requests": {"cpu": "100m", "memory": "128Mi"},
                                  "limits": {"cpu": "500m", "memory": "512Mi"}},
                    "volumeMounts": [{"name": "data", "mountPath": "/var/lib/postgresql/data"}],
                    "readinessProbe": {"exec": {"command": ["pg_isready", "-U", "postgres"]},
                                       "periodSeconds": 2, "failureThreshold": 60},
                }],
                "volumes": [{"name": "data", "emptyDir": {"sizeLimit": "2Gi"}}],
            },
        })
        kube("-n", namespace, "wait", "pod/postgres", "--for=condition=Ready",
             "--timeout=180s", timeout=210)
        kube("-n", namespace, "exec", "postgres", "--", "createdb", "-U", "postgres", "restored")
        with dump.open("rb") as stream, log.open("wb") as errors:
            result = subprocess.run(
                ["microk8s", "kubectl", "-n", namespace, "exec", "-i", "postgres", "--",
                 "pg_restore", "-U", "postgres", "-d", "restored",
                 "--exit-on-error", "--no-owner", "--no-acl"],
                stdin=stream, stdout=errors, stderr=subprocess.STDOUT, timeout=600,
            )
        if result.returncode:
            raise RuntimeError("Isolated PostgreSQL restore failed; inspect private restore log")
        count = int(kube(
            "-n", namespace, "exec", "postgres", "--", "psql", "-U", "postgres",
            "-d", "restored", "-Atc",
            "SELECT count(*) FROM information_schema.tables WHERE table_schema='public'",
        ).strip())
        if count == 0:
            raise RuntimeError("Restored PostgreSQL database has no application tables")
        return count
    finally:
        kube("delete", "namespace", namespace, "--wait=true", "--timeout=120s", timeout=150)


def main():
    os.umask(0o077)
    signal.signal(signal.SIGTERM, interrupted)
    signal.signal(signal.SIGINT, interrupted)
    with locked(STATE / "job.lock", nonblocking=True):
        snapshots = json.loads(subprocess.check_output([
            RESTIC, "snapshots", "--json", "--tag", "production",
            "--host", "ubuntu-pi5", "--path", str(STAGING), "--latest", "1",
        ]))
        if len(snapshots) != 1:
            raise RuntimeError("Exactly one latest approved production snapshot is required")
        snapshot = snapshots[0]["id"]
        size = int(subprocess.check_output(["du", "-sb", str(STAGING)]).split()[0])
        if shutil.disk_usage(STATE).free < size + 10 * 1024**3:
            raise RuntimeError("Insufficient space for full isolated restore plus 10 GiB reserve")
        with tempfile.TemporaryDirectory(prefix="restore-check-", dir=STATE) as tmp:
            target = Path(tmp)
            args = [RESTIC, "restore", snapshot, "--target", str(target)]
            with (STATE / "restore-files.log").open("wb") as log:
                subprocess.run(args, stdout=log, stderr=subprocess.STDOUT, check=True)
            restored = target / str(STAGING).lstrip("/")
            count = verify_tree(STAGING, restored)
            sqlite_checks = 0
            databases = list((restored / "hass").rglob("*.db")) + list((restored / "grafana").rglob("*.db"))
            for copy in databases:
                if not copy.is_file() or copy.is_symlink():
                    continue
                with copy.open("rb") as stream:
                    is_sqlite = stream.read(16) == b"SQLite format 3\x00"
                if is_sqlite:
                    with sqlite3.connect("file:" + quote(str(copy)) + "?mode=ro", uri=True) as db:
                        if db.execute("PRAGMA integrity_check").fetchall() != [("ok",)]:
                            raise RuntimeError("Restored SQLite integrity check failed")
                    sqlite_checks += 1
            tables = check_database(restored / "nextcloud-db.dump", STATE / "restore-database.log")
            snapshot = pin_acceptance(snapshots[0])
            atomic_json(STATE / "last-restore-check.json", {
                "snapshot": snapshot, "verified_files": count, "sqlite_checks": sqlite_checks,
                "postgresql_tables": tables, "full_file_tree": True,
                "completed_utc": datetime.now(timezone.utc).isoformat(),
                "scope": "Full staged application files and database import; no application startup or full node rebuild",
            })
            print(f"Isolated S3 restore passed: {count} files, {sqlite_checks} SQLite checks, "
                  f"{tables} PostgreSQL tables; full staged file tree verified.", flush=True)


if __name__ == "__main__":
    main()
