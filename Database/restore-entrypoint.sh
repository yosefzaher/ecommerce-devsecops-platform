#!/bin/bash
set -e

/opt/mssql/bin/sqlservr &
SQL_PID=$!

SA_PASS=$(cat "$MSSQL_SA_PASSWORD_FILE")

echo "Waiting for SQL Server to start..."
until /opt/mssql-tools18/bin/sqlcmd -S localhost -U sa -P "$SA_PASS" -C -Q "SELECT 1" >/dev/null 2>&1; do
  sleep 2
done
echo "SQL Server is ready!"

DB_EXISTS=$(/opt/mssql-tools18/bin/sqlcmd -S localhost -U sa -P "$SA_PASS" -C -h -1 -W -Q "SET NOCOUNT ON; SELECT COUNT(*) FROM sys.databases WHERE name = 'E-CommerceDB'" | xargs)

if [ "$DB_EXISTS" = "0" ]; then
  if [ -f /var/opt/mssql/init-backup/E-CommerceDB.bak ]; then
    echo "Database not found. Restoring E-CommerceDB from backup..."

    FILE_LIST=$(/opt/mssql-tools18/bin/sqlcmd -S localhost -U sa -P "$SA_PASS" -C -s "|" -W -Q "SET NOCOUNT ON; RESTORE FILELISTONLY FROM DISK = '/var/opt/mssql/init-backup/E-CommerceDB.bak'")
    DATA_LOGICAL=$(echo "$FILE_LIST" | awk -F'|' '$3=="D" {print $1; exit}' | xargs)
    LOG_LOGICAL=$(echo "$FILE_LIST" | awk -F'|' '$3=="L" {print $1; exit}' | xargs)

    /opt/mssql-tools18/bin/sqlcmd -S localhost -U sa -P "$SA_PASS" -C -Q "
      RESTORE DATABASE [E-CommerceDB]
      FROM DISK = '/var/opt/mssql/init-backup/E-CommerceDB.bak'
      WITH MOVE '$DATA_LOGICAL' TO '/var/opt/mssql/data/E-CommerceDB.mdf',
           MOVE '$LOG_LOGICAL' TO '/var/opt/mssql/data/E-CommerceDB_log.ldf',
           REPLACE;
    "
    rm -f /var/opt/mssql/init-backup/E-CommerceDB.bak
    echo "E-CommerceDB restored successfully and staging backup cleaned up!"
  else
    echo "No backup file found at /var/opt/mssql/init-backup/E-CommerceDB.bak. Starting with empty server."
  fi
else
  echo "E-CommerceDB already exists. Skipping restore."
fi

wait $SQL_PID