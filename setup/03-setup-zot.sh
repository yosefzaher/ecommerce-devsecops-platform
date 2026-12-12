#!/bin/bash
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ZOT_DIR="/zot"
KEYS_DIR="$ZOT_DIR/keys"
ZOT_URL="http://localhost:5000"

echo "📁 Setting up Zot directory at $ZOT_DIR..."
sudo mkdir -p "$ZOT_DIR/data" "$KEYS_DIR"
sudo chown -R "$(id -u):$(id -g)" "$ZOT_DIR"

cp "$SCRIPT_DIR/zot/config.json" "$ZOT_DIR/config.json"
cp "$SCRIPT_DIR/zot/docker-compose.yml" "$ZOT_DIR/docker-compose.yml"

echo "🚀 Starting Zot Registry..."
docker compose -f "$ZOT_DIR/docker-compose.yml" up -d

echo "⏳ Waiting for Zot API to be ready..."
until curl -fsS "$ZOT_URL/v2/" > /dev/null 2>&1; do
  sleep 2
done
echo "✅ Zot Registry is up and running!"

if [ ! -f "$KEYS_DIR/cosign.key" ]; then
  echo "✍️ Generating Cosign key pair (enter a password to encrypt cosign.key)..."
  docker run --rm -it \
    --user "$(id -u):$(id -g)" \
    -v "$KEYS_DIR:/keys" \
    -w /keys \
    ghcr.io/sigstore/cosign/cosign:latest generate-key-pair
else
  echo "✅ Cosign keys already exist in $KEYS_DIR."
fi

echo "📤 Registering cosign.pub in Zot Trust store..."
curl -fsS --data-binary @"$KEYS_DIR/cosign.pub" -X POST "$ZOT_URL/v2/_zot/ext/cosign" > /dev/null

docker compose -f "$ZOT_DIR/docker-compose.yml" restart zot

echo "🎉 Zot Registry + Trivy Scanner + Cosign Trust configured successfully!"