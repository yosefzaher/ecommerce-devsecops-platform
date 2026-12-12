# Click2Buy — Infrastructure, PKI & DevSecOps Setup Guide

This guide documents how to set up the infrastructure and security for the **Click2Buy** project from scratch: building a Public Key Infrastructure (**PKI**), connecting securely to AWS without static keys (**AWS IAM Roles Anywhere**), running a local image registry (**Zot OCI Registry**), and securing the container lifecycle with **Trivy** and **Cosign**.

---

## Setup Folder Structure (`setup/`)

```text
setup/
├── README.md                  # Full setup and operation guide
├── 01-generate-pki.sh         # Generates the Root CA and server certificate (X.509v3)
├── 02-setup-aws-helper.sh     # Installs aws_signing_helper and creates AWS Config files
├── 03-setup-zot.sh            # Runs Zot Registry and enables Trivy and Cosign Trust
├── zot/
│   ├── docker-compose.yml     # Compose file for the Zot container
│   └── config.json            # Zot settings (UI + Trivy CVE Scanner + Cosign Trust)
└── .gitignore                 # Prevents committing private keys or certificates to Git
```

---

## Prerequisites

Before you start, make sure the following are available on the server (Linux / WSL2 Ubuntu):

- **Docker Engine** and **Docker Compose v2**
- **OpenSSL** (to generate certificates)
- **AWS CLI v2** (to verify connectivity and retrieve secrets)
- **curl** and **jq**
- An **AWS** account with permission to create IAM, Roles Anywhere, Secrets Manager, and S3 resources

First, make all scripts executable:

```bash
cd setup
chmod +x 01-generate-pki.sh 02-setup-aws-helper.sh 03-setup-zot.sh
```

---

## Phase 1: Generate Local Certificates (Local PKI)

AWS IAM Roles Anywhere relies on X.509v3 certificates that meet strict requirements (`CA:TRUE` for the Root CA, and `CA:FALSE` with `digitalSignature` for the client certificate).

Run the first script:

```bash
./01-generate-pki.sh
```

The script creates the following files in `/etc/aws-iam-anywhere/certs/`:

| Files | Description |
|---|---|
| `PrivateCA.key` and `PrivateCA.pem` | Root CA private key and certificate |
| `client.key` and `client.pem` | Server private key and certificate signed by the Root CA |
| `openssl.cnf` and `v3.ext` | Certificate extension configuration files |

Display the Root CA certificate and copy all of it (including `BEGIN CERTIFICATE` and `END CERTIFICATE`) for use in the next phase:

```bash
cat /etc/aws-iam-anywhere/certs/PrivateCA.pem
```

---

## Phase 2: Manual Steps in the AWS Console

Perform the following steps in the AWS Management Console (in `eu-north-1` or the region you chose for your project).

### 1. Create an S3 Bucket for Database Backups

1. Open **S3** and click **Create bucket**.
2. Choose a unique name (e.g. `click2buy-db-backups`).
3. Keep **Block all public access** enabled.
4. Enable **Bucket Versioning** and **Server-side encryption (SSE-S3)**, then create the bucket.

### 2. Store Secrets in AWS Secrets Manager

Open **Secrets Manager** in the same region and create the following secrets.

**`click2buy/db-credentials`** (Other type of secret):

```json
{
  "username": "sa",
  "password": "YourStrongMSSQLPassword123!"
}
```

**`click2buy/app-secrets`** (Other type of secret):

```json
{
  "JwtSecretKey": "YourSuperSecretJwtSigningKeyMinimum32Chars",
  "ConnectionStrings__DefaultConnection": "Server=database,1433;Database=Click2BuyDb;User Id=sa;Password=YourStrongMSSQLPassword123!;TrustServerCertificate=True;"
}
```

**`click2buy/cosign-password`** (Plaintext):

Store the password you will use to encrypt the `cosign.key` image-signing key.

### 3. Create the IAM Policy and IAM Role

Open **IAM → Policies → Create policy** (choose the **JSON** tab) and create a policy named `Click2Buy-Workload-Policy`:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "ReadClick2BuySecrets",
      "Effect": "Allow",
      "Action": [
        "secretsmanager:GetSecretValue",
        "secretsmanager:DescribeSecret"
      ],
      "Resource": "arn:aws:secretsmanager:eu-north-1:*:secret:click2buy/*"
    },
    {
      "Sid": "ManageDatabaseBackups",
      "Effect": "Allow",
      "Action": [
        "s3:PutObject",
        "s3:GetObject",
        "s3:ListBucket"
      ],
      "Resource": [
        "arn:aws:s3:::click2buy-db-backups",
        "arn:aws:s3:::click2buy-db-backups/*"
      ]
    }
  ]
}
```

Then open **IAM → Roles → Create role**:

1. Choose **Custom trust policy** and paste the following to allow Roles Anywhere to assume the role:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Principal": {
        "Service": "rolesanywhere.amazonaws.com"
      },
      "Action": [
        "sts:AssumeRole",
        "sts:SetSourceIdentity",
        "sts:TagSession"
      ]
    }
  ]
}
```

2. Attach the `Click2Buy-Workload-Policy` policy, name the role `Click2Buy-App-Role`, then copy the **Role ARN**.

### 4. Configure AWS IAM Roles Anywhere

Open **IAM → Roles**, scroll to the bottom of the page, and click **Manage** next to **Roles Anywhere**.

**Create a Trust Anchor:**

1. Click **Create a trust anchor** and name it `Click2Buy-Root-CA`.
2. Choose **External certificate bundle** and paste the contents of `PrivateCA.pem` copied in Phase 1.
3. Click **Create** and copy the **Trust Anchor ARN**.

**Create a Profile:**

1. Go to **Profiles → Create a profile** and name it `Click2Buy-Prod-Profile`.
2. Select the `Click2Buy-App-Role` role and set the session duration (e.g. 1 hour).
3. Click **Create** and copy the **Profile ARN**.

---

## Phase 3: Connect the Server to AWS (AWS Signing Helper)

Once you have the three ARNs from the AWS Console, run the second script to install `aws_signing_helper` and generate the automatic authentication configuration:

```bash
TRUST_ANCHOR_ARN="arn:aws:rolesanywhere:eu-north-1:<ACCOUNT_ID>:trust-anchor/<TA_ID>" \
PROFILE_ARN="arn:aws:rolesanywhere:eu-north-1:<ACCOUNT_ID>:profile/<PROFILE_ID>" \
ROLE_ARN="arn:aws:iam::<ACCOUNT_ID>:role/Click2Buy-App-Role" \
./02-setup-aws-helper.sh
```

### Verification

Check that the server can obtain temporary STS credentials without any static access keys:

```bash
AWS_CONFIG_FILE=/etc/aws-iam-anywhere/aws_config_host aws sts get-caller-identity
```

If the `Account` and assumed role ARN appear, authentication is working correctly.

---

## Phase 4: Run Zot Registry and Enable Trivy and Cosign

The third script copies the Zot configuration to `/zot`, starts the local registry, generates the signing key pair (`cosign.key` and `cosign.pub`), and registers the public key in Zot to enable the Trust Shield:

```bash
./03-setup-zot.sh
```

> **Note:** The script will ask for a password to protect the private key `cosign.key`. Make sure it matches the value stored in `click2buy/cosign-password` in AWS Secrets Manager.

Open the Zot web UI at <http://localhost:5000>

On the first run, wait a few minutes for Zot to download the vulnerability database (`trivy-db`) in the background.

---

## Phase 5: Build, Scan, Sign, and Deploy (CI/CD & Prod Gates)

After completing the one-time setup, use the operation scripts in the project root folder.

### Build, Scan, and Sign Images (`./deploy-images.sh`)

- Builds all service images (`secrets`, `backup`, `database`, `backend`, `frontend`).
- Scans each image with Trivy and blocks pushing any image with fixable CRITICAL vulnerabilities (`--exit-code 1 --severity CRITICAL --ignore-unfixed`).
- Pushes the images that pass to Zot Registry.
- Retrieves the Cosign password from AWS Secrets Manager and signs each image's `sha256` digest.

### Verify and Run in Production (`./deploy-prod.sh`)

- Verifies each image's signature with the public key `/zot/keys/cosign.pub` before allowing it to run.
- Pulls only verified images (`docker compose pull`) and runs the containers on isolated networks (`docker compose up -d --no-build`).

---

## Troubleshooting

### Expired Server Certificate (`client.pem`)

If the certificate expires, delete only `client.pem` and rerun `./01-generate-pki.sh`. Keep `PrivateCA.pem` unchanged so you don't need to update the Trust Anchor in AWS.

### Orange Cosign Shield in the Zot UI

Make sure the public key is registered, then restart Zot to refresh its cache:

```bash
curl -fsS --data-binary @/zot/keys/cosign.pub -X POST "http://localhost:5000/v2/_zot/ext/cosign"
docker compose -f /zot/docker-compose.yml restart zot
```