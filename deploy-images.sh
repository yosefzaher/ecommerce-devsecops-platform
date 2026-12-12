#!/bin/bash
set -e

REGISTRY="localhost:5000/click2buy"
TAG="v1.0"
SERVICES=("secrets" "backup" "database" "backend" "frontend")

echo "🔐 Fetching Cosign password from AWS Secrets Manager..."
export AWS_CONFIG_FILE=/etc/aws-iam-anywhere/aws_config_docker
export COSIGN_PASSWORD=$(aws secretsmanager get-secret-value \
  --secret-id click2buy/cosign-password \
  --region eu-north-1 \
  --query SecretString \
  --output text)

if [ -z "$COSIGN_PASSWORD" ]; then
  echo "❌ Failed to fetch COSIGN_PASSWORD from Secrets Manager!"
  exit 1
fi

echo "🔨 Step 1: Building all images..."
docker compose build

for svc in "${SERVICES[@]}"; do
  IMAGE="$REGISTRY/$svc:$TAG"
  echo "=========================================="
  echo "🔍 Step 2: Scanning $IMAGE with Trivy..."

  docker run --rm \
    -v /var/run/docker.sock:/var/run/docker.sock \
    -v trivy-cache:/root/.cache/ \
    aquasec/trivy:latest image \
    --exit-code 1 \
    --severity CRITICAL \
    --ignore-unfixed \
    "$IMAGE"

  echo "📤 Step 3: Pushing $IMAGE to Zot..."
  docker push "$IMAGE"

  DIGEST=$(docker inspect --format='{{index .RepoDigests 0}}' "$IMAGE")

  echo "✍️ Step 4: Signing $DIGEST with Cosign..."
  docker run --rm --network host \
    -v /zot/keys:/keys:ro \
    -e COSIGN_PASSWORD="$COSIGN_PASSWORD" \
    ghcr.io/sigstore/cosign/cosign:latest sign \
    --key /keys/cosign.key \
    --allow-insecure-registry \
    --yes \
    "$DIGEST"
done

unset COSIGN_PASSWORD

echo "🚀 All images built, scanned, pushed, and cryptographically signed!"