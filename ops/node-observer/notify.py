#!/usr/bin/env python3
"""Send fixed-format run status without report text or exception details."""

import argparse
import json
import os
from pathlib import Path
import re
import sys
from urllib.error import HTTPError, URLError
from urllib.parse import urlencode
from urllib.request import Request, urlopen


def outcome_path(state, invocation):
    if not re.fullmatch(r"[a-f0-9]{32}", invocation):
        raise ValueError("Invalid systemd invocation ID")
    return state / "outcomes" / f"{invocation}.json"


def stage_name(value):
    stage = value.split("-", 1)[0]
    if stage not in ("collector", "review", "deploy", "backup", "restore"):
        raise argparse.ArgumentTypeError("Notification stage must be collector, review, deploy, backup, or restore")
    return stage


def deployment_message(result, repository, run_id, attempt):
    if result not in ("success", "failure", "cancelled"):
        raise ValueError("Invalid deployment result")
    if not re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", repository):
        raise ValueError("Invalid repository")
    if not re.fullmatch(r"[1-9][0-9]*", run_id) or not re.fullmatch(r"[1-9][0-9]*", attempt):
        raise ValueError("Invalid deployment run")
    status = {"success": "completed", "failure": "failed", "cancelled": "cancelled"}[result]
    return (
        f"Terraform deployment: {status}.\n"
        f"https://github.com/{repository}/actions/runs/{run_id}/attempts/{attempt}\n"
        "Terraform logs remain on the Pi. Application health is not verified by this notification."
    )


def message(stage, result, outcome, repository):
    if stage == "collector":
        return "Node observer: collection failed.\nNo review completed. Check the Pi's systemd journal."
    if result != "success" or outcome is None:
        return "Node observer: review failed.\nNo completed outcome confirmed. Check the Pi's systemd journal."
    count = outcome["finding_count"]
    if type(count) is not int or count < 0:
        raise ValueError("Invalid finding count")
    if type(outcome["partial"]) is not bool:
        raise ValueError("Invalid partial-telemetry status")
    text = f"Node observer: review completed.\nFindings: {count}"
    if outcome["partial"]:
        text += "\nTelemetry incomplete; inspect the report on the Pi."
    url = outcome["pr_url"]
    if url is not None:
        if not isinstance(url, str) or not re.fullmatch(
            rf"https://github.com/{re.escape(repository)}/pull/[0-9]+", url
        ):
            raise ValueError("Invalid draft PR URL")
        text += f"\nDraft PR: {url}"
    else:
        text += "\nNo draft PR created."
    return text + "\nDetails remain on the Pi."


def send(credentials, text):
    token = (credentials / "telegram-token").read_text().strip()
    chat = (credentials / "telegram-chat-id").read_text().strip()
    if not re.fullmatch(r"[0-9]+:[A-Za-z0-9_-]+", token) or not re.fullmatch(r"-?[0-9]+", chat):
        raise ValueError("Invalid Telegram credential format")
    request = Request(
        f"https://api.telegram.org/bot{token}/sendMessage",
        data=urlencode({
            "chat_id": chat, "text": text, "disable_web_page_preview": "true",
        }).encode(),
        method="POST",
    )
    try:
        with urlopen(request, timeout=20) as response:
            result = json.load(response)
    except (HTTPError, URLError, TimeoutError):
        # HTTP errors contain the bot token in their URL; never print the error.
        raise RuntimeError("Telegram delivery failed; check credentials and connectivity") from None
    if result.get("ok") is not True:
        raise RuntimeError("Telegram rejected the notification")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--stage", type=stage_name, required=True)
    parser.add_argument("--state", type=Path, default=Path("/var/lib/node-observer"))
    parser.add_argument("--repository", default="aaltonja/iotropolis")
    parser.add_argument("--credentials", type=Path)
    parser.add_argument("--result", choices=("success", "failure", "cancelled"))
    parser.add_argument("--run-id")
    parser.add_argument("--attempt")
    arguments = parser.parse_args()
    try:
        if arguments.stage in ("backup", "restore"):
            if arguments.result not in ("success", "failure") or arguments.credentials is None:
                raise ValueError("Backup/restore result and credentials are required")
            status = "completed" if arguments.result == "success" else "failed"
            if arguments.stage == "restore":
                text = (f"Isolated S3 restore test: {status}.\n"
                        "File and database checks only; no application startup or full node rebuild. Details remain on the Pi.")
            else:
                text = f"Encrypted S3 backup: {status}.\nDetails remain on the Pi; this is not a restore test."
            send(arguments.credentials, text)
            print(f"{arguments.stage}: Telegram status delivered")
            return
        if arguments.stage == "deploy":
            text = deployment_message(
                arguments.result, arguments.repository, arguments.run_id, arguments.attempt
            )
            if arguments.credentials is None:
                raise ValueError("Deployment credentials directory is required")
            send(arguments.credentials, text)
            print("deployment: Telegram status delivered")
            return
        result = os.environ["MONITOR_SERVICE_RESULT"]
        if arguments.stage == "collector" and result == "success":
            return
        receipt = None
        outcome = None
        if arguments.stage == "review":
            receipt = outcome_path(arguments.state, os.environ["MONITOR_INVOCATION_ID"])
            if result == "success" and receipt.exists():
                outcome = json.loads(receipt.read_text())
        text = message(arguments.stage, result, outcome, arguments.repository)
        send(Path(os.environ["CREDENTIALS_DIRECTORY"]), text)
        if receipt is not None:
            receipt.unlink(missing_ok=True)
        print("node-observer: Telegram status delivered")
    except (OSError, ValueError, KeyError, TypeError, RuntimeError) as error:
        print(f"{arguments.stage}: notification failed ({type(error).__name__}); check notification configuration", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
