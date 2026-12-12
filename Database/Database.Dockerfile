FROM mcr.microsoft.com/mssql/server:2025-latest

USER root
RUN mkdir -p /var/opt/mssql/init-backup && chown -R mssql:root /var/opt/mssql/init-backup

COPY E-CommerceDB.bak /var/opt/mssql/init-backup/E-CommerceDB.bak
COPY restore-entrypoint.sh /usr/local/bin/restore-entrypoint.sh

RUN sed -i 's/\r$//' /usr/local/bin/restore-entrypoint.sh && chmod +x /usr/local/bin/restore-entrypoint.sh
RUN chown mssql:root /var/opt/mssql/init-backup/E-CommerceDB.bak

USER mssql
ENTRYPOINT ["/usr/local/bin/restore-entrypoint.sh"]