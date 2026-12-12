# click2buy-devsecops-platform

[![.NET 8](https://img.shields.io/badge/.NET-8.0-512BD4?logo=dotnet&logoColor=white)](https://dotnet.microsoft.com/)
[![React](https://img.shields.io/badge/React-19-61DAFB?logo=react&logoColor=20232A)](https://react.dev/)
[![Docker](https://img.shields.io/badge/Docker-Compose-2496ED?logo=docker&logoColor=white)](https://docs.docker.com/compose/)
[![Zot](https://img.shields.io/badge/OCI%20Registry-Zot-5A67D8?logo=docker&logoColor=white)](https://zotregistry.dev/)
[![Trivy](https://img.shields.io/badge/Trivy-CVE%20Scanning-1904DA?logo=aqua&logoColor=white)](https://trivy.dev/)
[![Cosign](https://img.shields.io/badge/Cosign-Image%20Signing-111827?logo=sigstore&logoColor=white)](https://docs.sigstore.dev/cosign/)
[![AWS IAM Roles Anywhere](https://img.shields.io/badge/AWS-IAM%20Roles%20Anywhere-FF9900?logo=amazonaws&logoColor=111111)](https://docs.aws.amazon.com/rolesanywhere/latest/userguide/introduction.html)

Click2Buy is a containerized three-tier e-commerce platform with a security-focused image lifecycle. The stack packages a React/Vite single-page application served by hardened nginx:alpine, a .NET 8 Web API running in a hardened Debian 12-based runtime container, and Microsoft SQL Server. The release baseline is zero fixable Critical/High CVEs, with the checked-in gate enforcing the Critical portion before images are pushed. The build-to-runtime path is further protected with cryptographic image signing, runtime secret injection, isolated Docker networks, and temporary AWS credentials.

The repository is designed for a Linux or WSL2 host running Docker Compose. The default deployment publishes the application on http://localhost and the private Zot registry UI on http://localhost:5000.

## Architecture & Security Design

### Runtime and delivery workflow

~~~mermaid
flowchart LR
    Operator[Developer / Operator]

    subgraph Bootstrap[One-time infrastructure setup]
        PKI[OpenSSL Private PKI<br/>PrivateCA.pem + client.pem]
        RA[AWS IAM Roles Anywhere<br/>Trust Anchor + Profile + Role]
        Zot[Zot OCI Registry :5000<br/>UI + Trivy CVE DB + Trust]
        PKI --> RA
        RA --> Zot
    end

    subgraph Delivery[Build and release gates]
        Build[docker compose build]
        Scan[Trivy image scan<br/>exit 1 on CRITICAL<br/>ignore-unfixed]
        Push[Push image to Zot]
        Digest[Resolve immutable sha256 digest]
        Sign[Cosign sign digest]
        Build --> Scan --> Push --> Digest --> Sign
    end

    subgraph Runtime[Docker Compose runtime]
        Browser[Browser]
        Web[web<br/>nginx:alpine<br/>SPA + /api reverse proxy]
        API[backend<br/>.NET 8 Web API]
        DB[database<br/>Microsoft SQL Server]
        Init[init-secrets<br/>AWS Secrets Manager fetcher]
        Tmpfs[(app_secrets<br/>tmpfs volume)]
        Restore[init-restore<br/>latest S3 backup]
        Backup[backup<br/>scheduled archive + upload]
    end

    AWS[(AWS)]
    Secrets[(AWS Secrets Manager)]
    S3[(Private S3 bucket)]

    Operator --> Bootstrap
    Operator --> Delivery
    Sign -->|signed image| Zot
    Zot -->|deploy-prod.sh verifies cosign.pub| Runtime

    Browser -->|HTTP :80| Web
    Web -->|/api/ on app-net| API
    API -->|data-net| DB
    Init -->|temporary STS credentials| Secrets
    Init -->|write credentials| Tmpfs
    Tmpfs -.->|read-only mounts| API
    Tmpfs -.->|password file| DB
    Restore -->|read latest archive| S3
    Restore -->|seed / restore| DB
    Backup -->|scheduled upload| S3
    AWS --> Secrets
    AWS --> S3

    classDef security fill:#eef6ff,stroke:#2563eb,color:#111827;
    class PKI,RA,Scan,Digest,Sign,Tmpfs security;
~~~

### Detailed architecture design

![Click2Buy Architecture Design](./assets/Design.png)

The design image shows the Docker host, Zot local registry, service networks, tmpfs-backed secret volume, SQL data volume, S3 backup/restore flow, and AWS IAM Roles Anywhere trust path.

![DevSecOps Workflow](./assets/WorkFlow.gif)

The optional animation above should be stored at assets/workflow.gif when the repository includes the visual asset.

### Request and data flow

1. The web container serves the compiled React/Vite SPA through nginx:alpine.
2. Browser requests under /api/ are reverse-proxied to backend:8080; the backend is not published directly to the host.
3. The .NET API connects to SQL Server over the internal data-net network.
4. The init-secrets one-shot sidecar obtains temporary AWS credentials through IAM Roles Anywhere, reads the runtime secret payload from AWS Secrets Manager, and writes individual files into the app_secrets tmpfs volume.
5. The database and API consume those files through read-only mounts. The backup service uploads scheduled archives to the private S3 bucket, and init-restore can stage the latest archive when a fresh SQL data volume is detected.

### Network layout

| Network | Purpose | Exposure |
| --- | --- | --- |
| web-net | Host-facing network for web | Port 80 is published |
| app-net | web to backend traffic | internal: true |
| data-net | backend to database traffic | internal: true |
| health-net | Internal health/dependency checks | internal: true |
| secret-net | Dedicated network used by init-secrets | Service-scoped |
| egress-net | AWS/S3 access for restore and backup services | Service-scoped egress path |

The database is attached only to data-net. The API is attached to data-net, app-net, and health-net; it is not directly exposed to the host.

## Core Security Controls

### Zero-trust workload identity

- AWS access uses IAM Roles Anywhere, not long-lived AWS access keys.
- The host uses a custom OpenSSL X.509v3 private PKI consisting of a root CA, PrivateCA.pem, and a client certificate, client.pem, with its private key.
- aws_signing_helper is configured as an AWS SDK credential process and exchanges the certificate for short-lived STS session credentials.
- The workload role is scoped to the required Secrets Manager resources and the private S3 backup bucket. Review and reduce the policy resources and actions for each environment.
- Protect the host-side CA private key, client private key, Cosign private key, and AWS helper configuration. They are bootstrap credentials and are deliberately outside the application image.

### Supply-chain integrity

- The service images use multi-stage builds for the frontend and backend to keep build tooling out of their runtime layers.
- [deploy-images.sh](./deploy-images.sh) builds the images, scans each image with Trivy, pushes only passing images to Zot, resolves the registry digest, and signs the digest with Cosign.
- The checked-in CI gate uses --exit-code 1 --severity CRITICAL --ignore-unfixed. The release baseline is zero fixable Critical/High findings; run a separate HIGH,CRITICAL audit when the High-severity baseline is required.
- The Cosign key passphrase is fetched from AWS Secrets Manager at release time. It is not committed to the repository or baked into an image.
- Zot's trust extension registers cosign.pub and exposes the signature state through the registry UI. A green trust indicator means the artifact has a recognized signature.
- [deploy-prod.sh](./deploy-prod.sh) verifies every service image against /zot/keys/cosign.pub before pulling and starting the stack with docker compose up -d --no-build.

### Runtime secrets in tmpfs

- app_secrets is configured as a 16 MiB Docker tmpfs volume.
- init-secrets writes files such as db_password, Jwt__Key, Stripe__SecretKey, and ConnectionStrings__DefaultConnection into /run/secrets.
- The backend and database receive read-only mounts. The SQL Server password is supplied through MSSQL_SA_PASSWORD_FILE instead of a plain environment variable.
- Runtime application credentials are not stored in the repository, copied into images, or persisted in the application volume. Host-side PKI and signing key material remains separate and must be protected with filesystem permissions.

### Network segmentation

- The frontend is the only application service that publishes a host port.
- app-net, data-net, and health-net are marked internal: true in [docker-compose.yml](./docker-compose.yml).
- SQL Server is isolated from the frontend and the host; only the backend reaches it over data-net.
- AWS-facing backup and restore operations are separated onto egress-net, while secret initialization uses its own service-scoped path.

## Repository Structure

~~~text
.
├── Backend/
│   ├── ECommerce-API/                  # .NET 8 Web API
│   ├── E-Commerce.BLL/                 # Business logic layer
│   ├── E-Commerce.DAL/                 # Data access layer
│   └── Backend.Dockerfile              # Multi-stage ASP.NET build
├── Frontend/
│   ├── src/                            # React application
│   ├── package.json
│   ├── Frontend.Dockerfile             # Multi-stage Vite + nginx build
│   └── nginx.conf                      # SPA fallback and /api proxy
├── Database/
│   ├── Database.Dockerfile              # SQL Server image and restore entrypoint
│   ├── E-CommerceDB.bak                 # Seed database backup
│   └── restore-entrypoint.sh
├── Backup/
│   ├── Backup.Dockerfile                # Backup/restore utility image
│   ├── run-backup.sh                    # Archive and S3 upload workflow
│   └── restore-from-s3.sh               # Fresh-volume restore workflow
├── Secrets/
│   ├── InitSecrets.Dockerfile           # AWS CLI-based init image
│   └── fetch-secrets.sh                 # Secrets Manager to tmpfs fetcher
├── setup/
│   ├── 01-generate-pki.sh               # Generate the local CA and client cert
│   ├── 02-setup-aws-helper.sh           # Install/configure aws_signing_helper
│   ├── 03-setup-zot.sh                  # Start Zot and register Cosign trust
│   ├── zot/
│   │   ├── config.json                  # Zot UI, Trivy, and trust settings
│   │   └── docker-compose.yml           # Zot registry service
│   └── README.md                         # Detailed bootstrap guide
├── deploy-images.sh                     # Build, scan, push, and sign
├── deploy-prod.sh                       # Verify signatures and deploy
├── docker-compose.yml                   # Full runtime stack
└── README.md
~~~

## Prerequisites

Install or provide the following on the deployment host:

- Linux or WSL2 Ubuntu with Docker Engine and Docker Compose v2.
- OpenSSL, curl, jq, and AWS CLI v2.
- Permission to create or use AWS IAM Roles Anywhere, IAM roles and policies, AWS Secrets Manager secrets, CloudTrail, and an S3 bucket.
- Host ports 80 and 5000 available for the application and Zot registry.
- Outbound access to AWS, the Cosign image, and the Trivy vulnerability database during setup/build operations.

Run the commands below from the repository root unless a command explicitly changes directory.

## Quick Start & Deployment Flow

### 1. Bootstrap PKI, AWS identity, and Zot

The complete first-time setup, including AWS trust-anchor/profile creation and policy examples, is in [setup/README.md](./setup/README.md). Follow it in order.

~~~bash
cd /path/to/click2buy-devsecops-platform

cd setup
chmod +x 01-generate-pki.sh 02-setup-aws-helper.sh 03-setup-zot.sh

# Generate PrivateCA.pem, PrivateCA.key, client.pem, and client.key.
./01-generate-pki.sh
~~~

Complete the manual AWS steps described in [setup/README.md](./setup/README.md):

1. Create a private, versioned, encrypted S3 bucket for database backups.
2. Create the Secrets Manager entries required by the checked-in scripts.
3. Create the IAM workload role and least-privilege policy.
4. Create an IAM Roles Anywhere trust anchor from PrivateCA.pem.
5. Create an IAM Roles Anywhere profile that maps the trust anchor to the workload role.

Install and configure the AWS signing helper with the ARNs created in AWS:

~~~bash
TRUST_ANCHOR_ARN="arn:aws:rolesanywhere:eu-north-1:<ACCOUNT_ID>:trust-anchor/<TRUST_ANCHOR_ID>" \
PROFILE_ARN="arn:aws:rolesanywhere:eu-north-1:<ACCOUNT_ID>:profile/<PROFILE_ID>" \
ROLE_ARN="arn:aws:iam::<ACCOUNT_ID>:role/Click2Buy-App-Role" \
./02-setup-aws-helper.sh
~~~

Verify the host credential process before starting Docker:

~~~bash
AWS_CONFIG_FILE=/etc/aws-iam-anywhere/aws_config_host \
  aws sts get-caller-identity
~~~

Start Zot and create/register the Cosign key pair:

~~~bash
./03-setup-zot.sh
~~~

Open the Zot UI at http://localhost:5000. The registry configuration enables its UI, periodic Trivy database updates, and the Cosign trust extension.

Return to the repository root:

~~~bash
cd ..
~~~

### 2. Confirm the AWS secret contract

The checked-in scripts use these identifiers and fields:

| Consumer | Secret identifier | Required value |
| --- | --- | --- |
| Secrets/fetch-secrets.sh | prod/clicktobuy/secrets | JSON fields DB_SA_PASSWORD, JWT_KEY, and STRIPE_SECRET_KEY |
| deploy-images.sh | click2buy/cosign-password | The Cosign private-key passphrase as SecretString |

The Compose file uses eu-north-1, bucket clicktobuy-db-backups, and prefix sql-backups. If your AWS naming differs, update the scripts, Compose environment, and IAM policy together. Do not provision one set of secret names while leaving another set in the scripts.

Before deployment, confirm that the Docker-mounted AWS configuration exists at /etc/aws-iam-anywhere/aws_config_docker and that its credential_process references the client certificate and private key names generated by the PKI step. The helper config used on the host and the config mounted into containers can use different paths, but both must resolve inside their respective execution context.

### 3. Build, scan, push, and sign images

From the repository root:

~~~bash
chmod +x deploy-images.sh deploy-prod.sh
./deploy-images.sh
~~~

The script processes the following services with the v1.0 tag:

~~~text
localhost:5000/click2buy/secrets:v1.0
localhost:5000/click2buy/backup:v1.0
localhost:5000/click2buy/database:v1.0
localhost:5000/click2buy/backend:v1.0
localhost:5000/click2buy/frontend:v1.0
~~~

For each image, the script:

1. Builds it through docker compose build.
2. Runs Trivy with the configured CRITICAL vulnerability gate.
3. Pushes the image to Zot only after the scan passes.
4. Resolves the pushed image digest.
5. Signs the digest with Cosign using the key under /zot/keys.

### 4. Verify and deploy the production stack

~~~bash
./deploy-prod.sh
~~~

The production script verifies all five service signatures against /zot/keys/cosign.pub, pulls the verified references, and starts the stack without rebuilding:

~~~bash
docker compose pull
docker compose up -d --no-build
~~~

Check the deployment:

~~~bash
docker compose ps
docker compose logs --tail=100 init-secrets backend database backup web
~~~

Open the application at http://localhost. The backend health endpoint is available inside the Compose network at http://backend:8080/health and is used by the service healthcheck.

## Verification & Auditing

### Verify Cosign signatures

The same verification pattern used by [deploy-prod.sh](./deploy-prod.sh) can be run manually:

~~~bash
for service in secrets backup database backend frontend; do
  docker run --rm --network host \
    -v /zot/keys/cosign.pub:/cosign.pub:ro \
    ghcr.io/sigstore/cosign/cosign:latest verify \
    --key /cosign.pub \
    --allow-insecure-registry \
    "localhost:5000/click2buy/$service:v1.0"
done
~~~

Record the digest produced after the push for release evidence:

~~~bash
docker image inspect localhost:5000/click2buy/backend:v1.0 \
  --format '{{index .RepoDigests 0}}'
~~~

For stronger reproducibility in a shared registry, deploy by immutable digest and protect the v1.0 tag from being overwritten. The local workflow uses the fixed tag together with signature verification.

### Check Zot and trust status

~~~bash
curl -fsS http://localhost:5000/v2/
curl -fsS http://localhost:5000/v2/_catalog
~~~

Then open http://localhost:5000, locate each click2buy/* repository, and confirm that the Cosign trust indicator is green. If the trust indicator is not green, verify that /zot/keys/cosign.pub is the public key used to sign the images and that the key was registered during ./setup/03-setup-zot.sh.

### Run a High/Critical audit

The release script blocks fixable CRITICAL findings. To audit both High and Critical severities explicitly:

~~~bash
docker run --rm \
  -v /var/run/docker.sock:/var/run/docker.sock \
  -v trivy-cache:/root/.cache/ \
  aquasec/trivy:latest image \
  --severity HIGH,CRITICAL \
  --ignore-unfixed \
  localhost:5000/click2buy/backend:v1.0
~~~

Repeat for the other four images and retain the output with the release record.

### Audit IAM Roles Anywhere sessions with CloudTrail

Verify the active identity through the configured credential process:

~~~bash
AWS_CONFIG_FILE=/etc/aws-iam-anywhere/aws_config_host \
  aws sts get-caller-identity
~~~

In CloudTrail, filter the eu-north-1 event history for:

- Event source: rolesanywhere.amazonaws.com
- Event name: CreateSession
- The workload role ARN and expected certificate subject/source identity

The AWS CLI can retrieve recent CreateSession events for an initial audit:

~~~bash
aws cloudtrail lookup-events \
  --region eu-north-1 \
  --lookup-attributes AttributeKey=EventName,AttributeValue=CreateSession \
  --max-results 50 \
| jq '.Events[] | select(.CloudTrailEvent | contains("rolesanywhere.amazonaws.com"))'
~~~

Also review secretsmanager:GetSecretValue, s3:PutObject, and s3:GetObject events to confirm that access is coming from the expected role and is limited to the expected secrets and backup prefix.

### Inspect the runtime secret mount without printing secret values

~~~bash
BACKEND_CONTAINER="$(docker compose ps -q backend)"
docker inspect "$BACKEND_CONTAINER" --format '{{json .Mounts}}' | jq
~~~

Confirm that the backend mount is read-only and is backed by the app_secrets volume. Do not run commands that cat or otherwise print files under /run/secrets into logs or shell history.

## Operations and Troubleshooting

### init-secrets is unhealthy

Inspect the init logs and validate the AWS credential process:

~~~bash
docker compose logs init-secrets
AWS_CONFIG_FILE=/etc/aws-iam-anywhere/aws_config_host aws sts get-caller-identity
~~~

Common causes are an expired client certificate, an unavailable aws_signing_helper, a missing /etc/aws-iam-anywhere/aws_config_docker, an incorrect secret identifier, or an IAM policy that does not allow secretsmanager:GetSecretValue.

### Cosign verification fails

- Confirm Zot is running and the image reference points to localhost:5000.
- Confirm the image was pushed and signed after the most recent build.
- Confirm /zot/keys/cosign.pub matches the public key registered in Zot.
- Check that the tag was not overwritten after signing.
- --allow-insecure-registry is used because the local reference is HTTP; use TLS and remove that exception before exposing a registry outside the trusted host.

### Backups or restore do not work

~~~bash
docker compose logs backup init-restore
~~~

Check the S3 bucket, prefix, region, IAM permissions, and the AWS identity available inside the backup container. On a fresh sql_data volume, init-restore looks for the newest .tar.gz archive; if none exists, the database image's bundled backup is used when available.

### Preserve data during teardown

~~~bash
docker compose down
~~~

This stops the stack without removing named volumes. Avoid docker compose down -v unless deleting the SQL data and temporary secret volume is intentional.

## Deployment Security Notes

- The checked-in Zot and application Compose files publish plain HTTP locally. Bind them to a trusted interface or place them behind an authenticated TLS reverse proxy before using them on a shared network.
- Pin production images by immutable digest where the deployment environment supports it, and protect the Cosign private key and its passphrase independently.
- Rotate the IAM Roles Anywhere client certificate, AWS Secrets Manager values, and Cosign keys according to the environment's rotation policy. Re-register the new public Cosign key in Zot before using it for a release.
- Keep PrivateCA.key, client private keys, cosign.key, AWS configuration files, and runtime backup archives out of Git. The repository ignore rules already cover common certificate, key, environment, and test-backup patterns; verify the effective ignore rules before committing.

