#!/bin/bash

set -e

# Variables
NAMESPACE=${NAMESPACE}
RELEASE_NAME=${RELEASE_NAME}
TARGET_POD=${TARGET_POD}
CONTAINER_NAME=${CONTAINER_NAME:-""}
S3_BUCKET_BASE_PATH=${S3_BUCKET_BASE_PATH}
AWS_ACCESS_KEY_ID=${AWS_ACCESS_KEY_ID}
AWS_SECRET_ACCESS_KEY=${AWS_SECRET_ACCESS_KEY}
AWS_REGION=${AWS_REGION:-"eu-north-1"}

BACKUP_SOURCE_DIR=${BACKUP_SOURCE_DIR}
BACKUP_TMP_DIR="/tmp"

# Check required variables
if [ -z "$NAMESPACE" ]; then
  echo "ERROR: NAMESPACE is not set"
  exit 1
fi

if [ -z "$RELEASE_NAME" ]; then
  echo "ERROR: RELEASE_NAME is not set"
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

if [ -z "$BACKUP_SOURCE_DIR" ]; then
  echo "ERROR: BACKUP_SOURCE_DIR is not set"
  exit 1
fi

# Create timestamp for backup file
timezone_offset=$(date +%z)
timestamp=$(date +%Y-%m-%dT%H:%M:%S)

if [ "$timezone_offset" == "+0000" ]; then
  timestamp="${timestamp}Z"
else
  # (need to use sed as couldn't make it work with '%:z' in date command)
  timestamp="${timestamp}$(echo $timezone_offset | sed 's/\(..\)$/:\1/')"
fi

BACKUP_FILE="${RELEASE_NAME}-backup-${timestamp}.tar.gz"
BACKUP_FILE_PATH="${BACKUP_TMP_DIR}/${BACKUP_FILE}"

cleanup() {
  echo "Cleaning up temporary backup files..."
  rm -f "$BACKUP_FILE_PATH"
}

# Set up a trap to clean up the temporary backup file on exit
trap cleanup EXIT

# Compress and copy the backup source directory from the target pod to the current pod
echo "Compressing and copying the ${BACKUP_SOURCE_DIR} directory from the target pod to the current pod..."
if [ -z "$CONTAINER_NAME" ]; then
  kubectl exec -n ${NAMESPACE} ${TARGET_POD} -- tar -cz -C "${BACKUP_SOURCE_DIR}" . > "${BACKUP_FILE_PATH}"
else
  kubectl exec -n ${NAMESPACE} ${TARGET_POD} -c ${CONTAINER_NAME} -- tar -cz -C "${BACKUP_SOURCE_DIR}" . > "${BACKUP_FILE_PATH}"
fi

# Upload the backup to S3
echo "Uploading the backup to S3..."
aws s3 cp "$BACKUP_FILE_PATH" "s3://${S3_BUCKET_BASE_PATH}/${BACKUP_FILE}" --region "${AWS_REGION}"

echo "Backup ${BACKUP_FILE} has been successfully uploaded to S3"
