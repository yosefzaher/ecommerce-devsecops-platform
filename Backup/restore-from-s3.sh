#!/bin/sh
set -e

if [ -f /var/opt/mssql/data/E-CommerceDB.mdf ]; then
    echo "[Init-Restore] Database files already exist in volume. Skipping S3 download."
    exit 0
fi

echo "[Init-Restore] Fresh volume detected. Checking S3 for latest backup..."
LATEST_KEY=$(aws s3api list-objects-v2 \
    --bucket "${S3_BUCKET}" \
    --prefix "${S3_PATH}/" \
    --query 'sort_by(Contents[?ends_with(Key, `.tar.gz`)], &LastModified)[-1].Key' \
    --output text)

if [ -z "$LATEST_KEY" ] || [ "$LATEST_KEY" = "None" ]; then
    echo "[Init-Restore] No backups found in S3. Will use image default backup if available."
    exit 0
fi

echo "[Init-Restore] Downloading latest backup: $LATEST_KEY"
mkdir -p /tmp/restore /var/opt/mssql/init-backup
aws s3 cp "s3://${S3_BUCKET}/${LATEST_KEY}" /tmp/restore/latest.tar.gz

echo "[Init-Restore] Extracting backup archive..."
tar -xzf /tmp/restore/latest.tar.gz -C /tmp/restore
BAK_FILE=$(find /tmp/restore -name "*.bak" | head -n 1)

if [ -n "$BAK_FILE" ]; then
    mv "$BAK_FILE" /var/opt/mssql/init-backup/E-CommerceDB.bak
    chown 10001:0 /var/opt/mssql/init-backup/E-CommerceDB.bak
    echo "[Init-Restore] Successfully staged E-CommerceDB.bak for SQL Server!"
else
    echo "[Init-Restore] Warning: No .bak file found inside archive."
fi

rm -rf /tmp/restore