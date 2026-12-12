#!/bin/bash
set -e

echo "Fetching secrets from AWS Secrets Manager..."
SECRET=$(aws secretsmanager get-secret-value \
  --secret-id prod/clicktobuy/secrets \
  --region eu-north-1 \
  --query SecretString \
  --output text)

DB_PASS=$(echo "$SECRET" | jq -r .DB_SA_PASSWORD)
JWT_KEY=$(echo "$SECRET" | jq -r .JWT_KEY)
STRIPE_KEY=$(echo "$SECRET" | jq -r .STRIPE_SECRET_KEY)

if [ -z "$DB_PASS" ] || [ "$DB_PASS" = "null" ]; then
  echo "Error: Failed to parse secrets from JSON."
  exit 1
fi

printf "%s" "$DB_PASS" > /run/secrets/db_password
chown 10001:0 /run/secrets/db_password
chmod 400 /run/secrets/db_password

printf "%s" "$JWT_KEY" > /run/secrets/Jwt__Key
printf "%s" "$STRIPE_KEY" > /run/secrets/Stripe__SecretKey
printf "Server=database,1433;Database=E-CommerceDB;User Id=sa;Password=%s;TrustServerCertificate=True;" "$DB_PASS" > /run/secrets/ConnectionStrings__DefaultConnection

chmod 444 /run/secrets/Jwt__Key /run/secrets/Stripe__SecretKey /run/secrets/ConnectionStrings__DefaultConnection

echo "Secrets successfully written to /run/secrets (RAM)."

until (echo > /dev/tcp/backend/8080) >/dev/null 2>&1; do
  sleep 2
done

echo "Backend is up! Exiting init-secrets cleanly."
exit 0