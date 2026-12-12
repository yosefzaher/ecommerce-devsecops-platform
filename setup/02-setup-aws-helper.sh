#!/bin/bash
set -e

TRUST_ANCHOR_ARN="${TRUST_ANCHOR_ARN:-arn:aws:rolesanywhere:eu-north-1:ACCOUNT_ID:trust-anchor/ID}"
PROFILE_ARN="${PROFILE_ARN:-arn:aws:rolesanywhere:eu-north-1:ACCOUNT_ID:profile/ID}"
ROLE_ARN="${ROLE_ARN:-arn:aws:iam::ACCOUNT_ID:role/Click2Buy-App-Role}"

BIN_PATH="/usr/local/bin/aws_signing_helper"
CONF_DIR="/etc/aws-iam-anywhere"
PKI_DIR="$CONF_DIR/certs"

if [ ! -f "$BIN_PATH" ]; then
  echo "⬇️ Downloading aws_signing_helper..."
  curl -sL "https://rolesanywhere.amazonaws.com/releases/1.4.0/X86_64/Linux/aws_signing_helper" -o /tmp/aws_signing_helper
  chmod +x /tmp/aws_signing_helper
  sudo mv /tmp/aws_signing_helper "$BIN_PATH"
else
  echo "✅ aws_signing_helper already installed."
fi

sudo mkdir -p "$CONF_DIR"
cat <<EOF | sudo tee "$CONF_DIR/aws_config_host" > /dev/null
[default]
region = eu-north-1
credential_process = $BIN_PATH credential-process --certificate $PKI_DIR/server.crt --private-key $PKI_DIR/server.key --trust-anchor-arn $TRUST_ANCHOR_ARN --profile-arn $PROFILE_ARN --role-arn $ROLE_ARN
EOF

echo "✅ AWS IAM Roles Anywhere configured at $CONF_DIR/aws_config_host"