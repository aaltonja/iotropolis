#!/usr/bin/python3
import argparse
from contextlib import contextmanager
from datetime import datetime, timezone
import fcntl
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import time


STATE = Path("/var/lib/iotropolis-backup")
STAGING = STATE / "staging"
JOURNAL = STATE / "paused.json"
MAINTENANCE_LOCK = Path("/var/lib/iotropolis-maintenance/operation.lock")
RESTIC = "/usr/local/sbin/iotropolis-restic"
APPS = (
    ("nextcloud", "deployment", "nextcloud", "nextcloud-nextcloud"),
    ("hass", "statefulset", "hass", "hass-hass-0"),
    ("z2m", "statefulset", "z2m", "data-volume-z2m-0"),
    ("grafana", "deployment", "grafana", "grafana"),
    ("mqtt", "deployment", "mosquitto", "mosquitto-data"),
)


def atomic_json(path, value):
    temp = path.with_suffix(".tmp")
    with temp.open("w") as stream:
        json.dump(value, stream)
        stream.flush()
        os.fsync(stream.fileno())
    temp.replace(path)
    directory = os.open(path.parent, os.O_DIRECTORY)
    try:
        os.fsync(directory)
    finally:
        os.close(directory)


@contextmanager
def locked(path, nonblocking=False):
    with path.open("a") as stream:
        fcntl.flock(stream, fcntl.LOCK_EX | (fcntl.LOCK_NB if nonblocking else 0))
        yield


def kube(*args, timeout=45):
    return subprocess.check_output(
        ["microk8s", "kubectl", "--request-timeout=30s", *args],
        timeout=timeout,
    )


def obj(*args):
    return json.loads(kube(*args, "-o", "json"))


def scale(app, before, after):
    namespace, kind, name, _ = app
    kube("-n", namespace, "scale", f"{kind}/{name}",
         f"--current-replicas={before}", f"--replicas={after}")


def recover():
    if not JOURNAL.exists():
        return
    record = json.loads(JOURNAL.read_text())
    app = tuple(record["app"])
    if app not in APPS or record["replicas"] != 1:
        raise RuntimeError("Invalid pause journal; refusing to scale an unknown workload")
    namespace, kind, name, _ = app
    controller = obj("-n", namespace, "get", kind, name)
    current = controller["spec"]["replicas"]
    if current == 0:
        scale(app, 0, record["replicas"])
    elif current != record["replicas"]:
        raise RuntimeError("Replica conflict during recovery; pause journal retained")
    kube("-n", namespace, "rollout", "status", f"{kind}/{name}",
         "--timeout=300s", timeout=330)
    JOURNAL.unlink()
    print(f"Recovered {namespace}/{name}", flush=True)


@contextmanager
def paused(app):
    namespace, kind, name, _ = app
    controller = obj("-n", namespace, "get", kind, name)
    if controller["spec"]["replicas"] != 1:
        raise RuntimeError(f"Expected one replica for {namespace}/{name}")
    selector = controller["spec"]["selector"]
    if selector.get("matchExpressions"):
        raise RuntimeError("Expression selectors are not supported for backup pauses")
    labels = ",".join(f"{k}={v}" for k, v in selector["matchLabels"].items())
    if not labels:
        raise RuntimeError("Empty workload selector")
    atomic_json(JOURNAL, {"app": app, "replicas": 1})
    try:
        scale(app, 1, 0)
        deadline = time.monotonic() + 180
        while obj("-n", namespace, "get", "pods", "-l", labels)["items"]:
            if time.monotonic() > deadline:
                raise TimeoutError(f"Pods did not stop for {namespace}/{name}")
            time.sleep(2)
        yield controller
    finally:
        recover()


def volume(app):
    namespace, _, _, claim = app
    pvc = obj("-n", namespace, "get", "pvc", claim)
    if pvc["status"]["phase"] != "Bound":
        raise RuntimeError(f"Unbound backup PVC: {namespace}/{claim}")
    pv = obj("get", "pv", pvc["spec"]["volumeName"])
    source = Path(pv["spec"]["hostPath"]["path"]).resolve(strict=True)
    allowed = Path("/var/snap/microk8s/common/default-storage")
    if not source.is_relative_to(allowed) or not source.is_dir() or source == allowed:
        raise RuntimeError("Backup source is not an individual MicroK8s hostpath volume")
    return source


def sync(source, destination, warm=False):
    result = subprocess.run(
        ["rsync", "-aHAX", "--numeric-ids", "--delete", "--one-file-system",
         f"{source}/", f"{destination}/"],
        check=False,
    )
    if result.returncode == 24 and warm:
        print("Warm copy had vanished live files; stopped final sync will recheck", flush=True)
    elif result.returncode:
        raise subprocess.CalledProcessError(result.returncode, result.args)


def prepare():
    sources = [(app, volume(app)) for app in APPS]
    STAGING.mkdir(mode=0o700, exist_ok=True)
    total = sum(int(subprocess.check_output(["du", "-sb", str(p)]).split()[0])
                for _, p in sources)
    existing = int(subprocess.check_output(["du", "-sb", str(STAGING)]).split()[0])
    if shutil.disk_usage(STATE).free < max(0, total - existing) + 10 * 1024**3:
        raise RuntimeError("Insufficient space for staging plus 10 GiB reserve")
    manifests = []
    for app, source in sources:
        destination = STAGING / app[0]
        destination.mkdir(mode=0o700, exist_ok=True)
        print(f"Preparing {app[0]} local copy", flush=True)
        sync(source, destination, warm=True)
        with paused(app) as controller:
            sync(source, destination)
            if app[0] == "nextcloud":
                dump = STAGING / "nextcloud-db.dump"
                with dump.with_suffix(".tmp").open("wb") as stream:
                    subprocess.run(
                        ["microk8s", "kubectl", "-n", "nextcloud", "exec",
                         "nextcloud-db-0", "-c", "postgres", "--", "pg_dump",
                         "-U", "nextcloud", "-Fc", "nextcloud"],
                        stdout=stream, check=True, timeout=600,
                    )
                if dump.with_suffix(".tmp").stat().st_size == 0:
                    raise RuntimeError("Empty database dump")
                dump.with_suffix(".tmp").replace(dump)
        manifests.append({
            "namespace": app[0], "controller": f"{app[1]}/{app[2]}",
            "claim": app[3], "source": str(source),
            "images": [c["image"] for c in controller["spec"]["template"]["spec"]["containers"]],
        })
    secrets = kube("get", "secrets", "-A", "-o", "json")
    (STAGING / "kubernetes-secrets.json").write_bytes(secrets)
    atomic_json(STAGING / "manifest.json", {
        "prepared_utc": datetime.now(timezone.utc).isoformat(), "applications": manifests,
    })


def run(retention):
    with locked(STATE / "job.lock", nonblocking=True):
        with locked(MAINTENANCE_LOCK):
            recover()
            prepare()
        print("All applications resumed; starting encrypted S3 transfer", flush=True)
        with (STATE / "restic-backup.jsonl").open("w") as log:
            subprocess.run(
                [RESTIC, "backup", "--json", "--host", "ubuntu-pi5",
                 "--tag", "pending-production", str(STAGING)],
                stdout=log, check=True,
            )
        summaries = [json.loads(line) for line in (STATE / "restic-backup.jsonl").read_text().splitlines()
                     if json.loads(line).get("message_type") == "summary"]
        if len(summaries) != 1 or not summaries[0].get("snapshot_id"):
            raise RuntimeError("Backup succeeded without an identifiable snapshot")
        subprocess.run([RESTIC, "check"], check=True)
        subprocess.run([
            RESTIC, "tag", "--add", "production", "--remove", "pending-production",
            summaries[0]["snapshot_id"],
        ], check=True)
        if retention:
            subprocess.run([
                RESTIC, "forget", "--tag", "production", "--group-by", "host,paths",
                "--keep-daily", "7", "--keep-weekly", "4", "--keep-monthly", "3",
                "--keep-tag", "recovery-accepted",
            ], check=True)
            if datetime.now(timezone.utc).weekday() == 6:
                subprocess.run([RESTIC, "prune", "--max-repack-size", "1G"], check=True)
        receipt = {
            "completed_utc": datetime.now(timezone.utc).isoformat(),
            "retention_enabled": retention,
        }
        subprocess.run(["/usr/bin/python3", "/opt/iotropolis-backup/freshness.py", "publish"], check=True)
        atomic_json(STATE / "last-success.json", receipt)
        print("Encrypted production backup and repository check completed", flush=True)


def interrupted(signum, frame):
    raise InterruptedError(f"Backup interrupted by signal {signum}")


def main():
    os.umask(0o077)
    parser = argparse.ArgumentParser()
    parser.add_argument("mode", choices=["run", "recover"])
    parser.add_argument("--retention", action="store_true")
    args = parser.parse_args()
    signal.signal(signal.SIGTERM, interrupted)
    signal.signal(signal.SIGINT, interrupted)
    if args.mode == "run":
        run(args.retention)
    else:
        with locked(MAINTENANCE_LOCK):
            deadline = time.monotonic() + 600
            while JOURNAL.exists():
                try:
                    recover()
                except (subprocess.CalledProcessError, subprocess.TimeoutExpired):
                    if time.monotonic() >= deadline:
                        raise
                    print("Waiting for application recovery; journal retained", flush=True)
                    time.sleep(10)


if __name__ == "__main__":
    main()
