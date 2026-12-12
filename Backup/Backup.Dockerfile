FROM offen/docker-volume-backup:v2

RUN apk add --no-cache jq gcompat aws-cli inotify-tools

COPY run-backup.sh /usr/local/bin/run-backup.sh
COPY restore-from-s3.sh /usr/local/bin/restore-from-s3.sh

RUN sed -i 's/\r$//' /usr/local/bin/run-backup.sh /usr/local/bin/restore-from-s3.sh && \
    chmod +x /usr/local/bin/run-backup.sh /usr/local/bin/restore-from-s3.sh

ENTRYPOINT ["/usr/local/bin/run-backup.sh"]
CMD ["-foreground"]