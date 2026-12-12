#!/bin/sh
set -e

upload_file() {
    FILE="$1"
    FILE_NAME=$(basename "$FILE")
    echo "[S3-Uploader] Uploading $FILE_NAME to s3://${S3_BUCKET}/${S3_PATH}/ ..."
    aws s3 cp "$FILE" "s3://${S3_BUCKET}/${S3_PATH}/${FILE_NAME}"
    echo "[S3-Uploader] Successfully uploaded $FILE_NAME to S3!"
}

if [ "$1" = "-foreground" ]; then
    (
        inotifywait -m -e moved_to -e close_write --format '%w%f' /archive | while read NEW_FILE; do
            case "$NEW_FILE" in
                *.tar.gz)
                    upload_file "$NEW_FILE"
                    ;;
            esac
        done
    ) &

    exec /usr/bin/backup "$@"
else
    /usr/bin/backup "$@"
    LATEST_FILE=$(ls -t /archive/*.tar.gz 2>/dev/null | head -n 1)
    if [ -n "$LATEST_FILE" ]; then
        upload_file "$LATEST_FILE"
    fi
fi