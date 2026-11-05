#!/usr/bin/python3
"""Publish a minimal success heartbeat; independently check S3's timestamp."""

import argparse
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import subprocess


KEY = "monitoring/backup-success"
MAX_AGE_HOURS = 36


def check_timestamp(value, now):
    completed = datetime.fromisoformat(value.replace("Z", "+00:00"))
    if completed.tzinfo is None:
        raise ValueError("S3 timestamp must include timezone")
    age = (now - completed).total_seconds()
    if not 0 <= age <= MAX_AGE_HOURS * 3600:
        raise RuntimeError("Backup heartbeat missing, invalid or older than 36 hours")
    return age


def publish():
    import boto3

    config = Path("/etc/iotropolis-backup")
    repository = (config / "repository").read_text().strip()
    prefix = "s3:s3.eu-north-1.amazonaws.com/"
    if not repository.startswith(prefix) or not repository.endswith("/repository"):
        raise ValueError("Unexpected repository URL")
    bucket = repository[len(prefix):].removesuffix("/repository")
    client = boto3.client(
        "s3", region_name="eu-north-1",
        aws_access_key_id=(config / "access-key-id").read_text().strip(),
        aws_secret_access_key=(config / "secret-access-key").read_text().strip(),
    )
    client.put_object(Bucket=bucket, Key=KEY, Body=b"backup-complete\n",
                      ServerSideEncryption="AES256", ContentType="text/plain")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("mode", choices=["publish", "check"])
    args = parser.parse_args()
    if args.mode == "publish":
        publish()
        return
    result = subprocess.check_output([
        "aws", "s3api", "head-object", "--bucket", os.environ["BACKUP_BUCKET"],
        "--key", KEY, "--output", "json",
    ])
    age = check_timestamp(json.loads(result)["LastModified"], datetime.now(timezone.utc))
    print(f"Backup heartbeat healthy ({age / 3600:.1f} hours old)")


if __name__ == "__main__":
    main()
