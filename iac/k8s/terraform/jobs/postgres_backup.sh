#!/bin/bash

set -e

# Variables
NAMESPACE=${NAMESPACE}
S3_BUCKET_BASE_PATH=${S3_BUCKET_BASE_PATH}
AWS_ACCESS_KEY_ID=${AWS_ACCESS_KEY_ID}
AWS_SECRET_ACCESS_KEY=${AWS_SECRET_ACCESS_KEY}
AWS_REGION=${AWS_REGION:-"eu-north-1"}
DB_POD=${DB_POD:-"nextcloud-db-0"}
DB_USER=${DB_USER:-"nextcloud"}
DB_NAME=${DB_NAME:-"nextcloud"}

BACKUP_TMP_DIR="/tmp"

# Check required variables
if [ -z "$NAMESPACE" ]; then
  echo "ERROR: NAMESPACE is not set"
  exit 1
fi

if [ -z "$S3_BUCKET_BASE_PATH" ]; then
  echo "ERROR: S3_BUCKET_BASE_PATH is not set"
  exit 1
fi

if [ -z "$AWS_ACCESS_KEY_ID" ]; then
  echo "ERROR: AWS_ACCESS_KEY_ID is not set"
  exit 1
fi

if [ -z "$AWS_SECRET_ACCESS_KEY" ]; then
  echo "ERROR: AWS_SECRET_ACCESS_KEY is not set"
  exit 1
fi

# Create timestamp for backup file
timezone_offset=$(date +%z)
timestamp=$(date +%Y-%m-%dT%H:%M:%S)

if [ "$timezone_offset" == "+0000" ]; then
  timestamp="${timestamp}Z"
else
  timestamp="${timestamp}$(echo $timezone_offset | sed 's/\(..\)$/:\1/')"
fi

BACKUP_FILE="nextcloud-db-backup-${timestamp}.sql.gz"
BACKUP_FILE_PATH="${BACKUP_TMP_DIR}/${BACKUP_FILE}"

cleanup() {
  echo "Cleaning up temporary backup files..."
  rm -f "$BACKUP_FILE_PATH"
}

trap cleanup EXIT

echo "Dumping PostgreSQL database '${DB_NAME}' from pod ${DB_POD}..."
kubectl exec -n "${NAMESPACE}" "${DB_POD}" -- pg_dump -U "${DB_USER}" "${DB_NAME}" | gzip > "${BACKUP_FILE_PATH}"

echo "Uploading to S3 with Standard storage class..."
aws s3 cp "${BACKUP_FILE_PATH}" "s3://${S3_BUCKET_BASE_PATH}/${BACKUP_FILE}" --region "${AWS_REGION}" --storage-class STANDARD

echo "Removing previous DB backups from s3://${S3_BUCKET_BASE_PATH}/..."
aws s3 ls "s3://${S3_BUCKET_BASE_PATH}/" --region "${AWS_REGION}" | awk '{print $4}' | grep -v "^${BACKUP_FILE}$" | while read old; do
  aws s3 rm "s3://${S3_BUCKET_BASE_PATH}/${old}" --region "${AWS_REGION}"
done

echo "PostgreSQL backup complete: ${BACKUP_FILE}"
