#!/bin/bash
set -e

REGISTRY="localhost:5000/click2buy"
TAG="v1.0"
SERVICES=("secrets" "backup" "database" "backend" "frontend")

echo "🛡️ Verifying cryptographic signatures before deployment..."

for svc in "${SERVICES[@]}"; do
  IMAGE="$REGISTRY/$svc:$TAG"
  echo "Checking signature for $IMAGE ..."

  docker run --rm --network host \
    -v /zot/keys/cosign.pub:/cosign.pub:ro \
    ghcr.io/sigstore/cosign/cosign:latest verify \
    --key /cosign.pub \
    --allow-insecure-registry \
    "$IMAGE" > /dev/null

  echo "✅ Signature verified for $IMAGE"
done

echo "🚀 All signatures valid! Starting production stack..."
docker compose pull
docker compose up -d --no-build