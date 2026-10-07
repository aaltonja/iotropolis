#!/usr/bin/env python3
"""Collect an allowlisted health snapshot without logs or workload credentials."""

import argparse
import datetime
import json
import math
import os
from pathlib import Path
import shutil
import subprocess
import sys
from urllib.parse import urlencode


QUERIES = {
    "cpu_busy_24h_average_percent": '100 * (1 - avg(avg_over_time(rate(node_cpu_seconds_total{mode="idle"}[5m])[24h:5m])))',
    "memory_used_24h_average_percent": "100 * avg(avg_over_time((1 - node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes)[24h:5m]))",
    "root_disk_free_percent": '100 * min(node_filesystem_avail_bytes{mountpoint="/"} / node_filesystem_size_bytes{mountpoint="/"})',
    "root_disk_free_in_7d_bytes": 'min(predict_linear(node_filesystem_avail_bytes{mountpoint="/"}[24h], 7 * 86400))',
    "temperature_24h_max_celsius": "max(max_over_time(node_hwmon_temp_celsius[24h]))",
    "container_cpu_24h_average_cores": 'sum by (namespace, pod, container) (avg_over_time(rate(container_cpu_usage_seconds_total{container!="",container!="POD"}[5m])[24h:5m]))',
    "container_memory_24h_max_bytes": 'max by (namespace, pod, container) (max_over_time(container_memory_working_set_bytes{container!="",container!="POD"}[24h]))',
    "container_restarts_24h": "sum by (namespace, pod, container) (increase(kube_pod_container_status_restarts_total[24h]))",
    "scrape_targets_down": "sum(1 - up)",
}


def command_json(arguments):
    result = subprocess.run(
        arguments, check=True, capture_output=True, text=True, timeout=60
    )
    return json.loads(result.stdout)


def nodes(data):
    return [
        {
            "name": item["metadata"]["name"],
            "capacity": item["status"].get("capacity", {}),
            "allocatable": item["status"].get("allocatable", {}),
            "conditions": [
                {"type": condition["type"], "status": condition["status"]}
                for condition in item["status"].get("conditions", [])
            ],
            "versions": {
                key: item["status"].get("nodeInfo", {}).get(key)
                for key in ("kernelVersion", "osImage", "kubeletVersion", "containerRuntimeVersion")
            },
        }
        for item in data["items"]
    ]


def pods(data):
    output = []
    for item in data["items"]:
        statuses = {
            status["name"]: status
            for status in item["status"].get("containerStatuses", [])
        }
        containers = []
        for container in item["spec"].get("containers", []):
            status = statuses.get(container["name"], {})
            state = status.get("state", {})
            containers.append({
                "name": container["name"],
                "image": container["image"],
                "resources": container.get("resources", {}),
                "ready": status.get("ready", False),
                "restarts": status.get("restartCount", 0),
                "state": next(iter(state), "unknown"),
                "reason": next(
                    (value.get("reason") for value in state.values() if value.get("reason")),
                    None,
                ),
                "last_termination_reason": status.get("lastState", {}).get("terminated", {}).get("reason"),
            })
        output.append({
            "namespace": item["metadata"]["namespace"],
            "name": item["metadata"]["name"],
            "phase": item["status"].get("phase"),
            "node": item["spec"].get("nodeName"),
            "containers": containers,
        })
    return output


def prometheus(data):
    if data.get("status") != "success" or data["data"]["resultType"] != "vector":
        raise ValueError("Prometheus did not return a successful instant vector")
    results = data["data"]["result"]
    if not results:
        raise ValueError("Prometheus returned no data")
    if len(results) > 200:
        raise ValueError("Prometheus result exceeds the 200-series limit")
    if any(not math.isfinite(float(result["value"][1])) for result in results):
        raise ValueError("Prometheus returned a non-finite value")
    return [
        {
            "labels": {
                key: value for key, value in result["metric"].items()
                if key in ("namespace", "pod", "container")
            },
            "timestamp": result["value"][0],
            "value": result["value"][1],
        }
        for result in results
    ]


def collect(service):
    snapshot = {
        "schema_version": 1,
        "collected_at": datetime.datetime.now(datetime.timezone.utc).isoformat(),
        "sections": {},
        "errors": {},
    }

    def section(name, operation):
        try:
            snapshot["sections"][name] = operation()
        except (subprocess.SubprocessError, OSError, ValueError, KeyError, TypeError) as error:
            # Never copy command output: an API error can contain unfiltered data.
            snapshot["errors"][name] = type(error).__name__
            print(f"node-observer: collection failed for {name}: {type(error).__name__}", file=sys.stderr)

    kubectl = ["/snap/bin/microk8s", "kubectl", "--request-timeout=45s"]
    section("nodes", lambda: nodes(command_json(kubectl + ["get", "nodes", "-o", "json"])))
    section("pods", lambda: pods(command_json(kubectl + ["get", "pods", "-A", "-o", "json"])))
    section("host_disk", lambda: dict(zip(
        ("total_bytes", "used_bytes", "free_bytes"), shutil.disk_usage("/")
    )))
    section("host_load", lambda: {"load_1m_5m_15m": os.getloadavg(), "cpu_count": os.cpu_count()})
    section("host_temperature_celsius", lambda: int(
        Path("/sys/class/thermal/thermal_zone0/temp").read_text()
    ) / 1000)
    for name, query in QUERIES.items():
        path = f"/api/v1/namespaces/monitoring/services/{service}/proxy/api/v1/query?"
        section(name, lambda query=query, path=path: prometheus(command_json(
            kubectl + ["get", "--raw", path + urlencode({"query": query, "timeout": "30s"})]
        )))
    return snapshot


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--prometheus-service", default="http:prometheus-server:80")
    arguments = parser.parse_args()
    snapshot = collect(arguments.prometheus_service)
    temporary = arguments.output.with_suffix(".tmp")
    temporary.write_text(json.dumps(snapshot, indent=2) + "\n")
    temporary.chmod(0o640)
    temporary.replace(arguments.output)
    if snapshot["errors"]:
        print("node-observer: partial snapshot; automatic PR publication will be blocked", file=sys.stderr)


if __name__ == "__main__":
    main()
