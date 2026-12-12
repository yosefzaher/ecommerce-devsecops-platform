#!/bin/bash
set -e

PKI_DIR="/etc/aws-iam-anywhere/certs"
echo "🔐 Creating PKI directory at $PKI_DIR..."
sudo mkdir -p "$PKI_DIR"
cd "$PKI_DIR"

cat << 'EOF' | sudo tee "$PKI_DIR/openssl.cnf" > /dev/null
[ default ]
name                    = click2buy-ca
domain_suffix           = click2buy.local
default_ca              = ca_default

[ policy ]
commonName              = supplied
stateOrProvinceName     = supplied
countryName             = supplied
emailAddress            = supplied
organizationName        = supplied
organizationalUnitName  = supplied

[ req ]
default_bits        = 4096
encrypt_key         = no
utf8                = yes
distinguished_name  = ca_dn
string_mask         = utf8only
default_md          = sha256
x509_extensions     = v3_ca
prompt              = no

[ ca_dn ]
countryName                     = EG
stateOrProvinceName             = Dakahlia
localityName                    = Mansoura
organizationName                = Click2Buy
organizationalUnitName          = DevSecOps
commonName                      = Click2Buy-Root-CA
emailAddress                    = admin@click2buy.local

[ v3_ca ]
basicConstraints        = critical, CA:TRUE
subjectKeyIdentifier    = hash
authorityKeyIdentifier  = keyid:always, issuer:always
keyUsage                = critical, cRLSign, digitalSignature, keyCertSign
EOF

cat << 'EOF' | sudo tee "$PKI_DIR/v3.ext" > /dev/null
authorityKeyIdentifier=keyid,issuer
basicConstraints=CA:FALSE
keyUsage = digitalSignature, nonRepudiation, keyEncipherment, dataEncipherment
EOF

if [ ! -f "$PKI_DIR/PrivateCA.pem" ]; then
  echo "📜 Generating Root CA (PrivateCA.key & PrivateCA.pem)..."
  sudo openssl genrsa -out "$PKI_DIR/PrivateCA.key" 4096
  sudo openssl req -new -x509 -days 3650 \
    -key "$PKI_DIR/PrivateCA.key" \
    -out "$PKI_DIR/PrivateCA.pem" \
    -config "$PKI_DIR/openssl.cnf" \
    -extensions v3_ca
else
  echo "✅ PrivateCA.pem already exists, skipping."
fi

if [ ! -f "$PKI_DIR/client.pem" ]; then
  echo "🖥️ Generating Client/Server Certificate (client.key & client.pem)..."
  sudo openssl genrsa -out "$PKI_DIR/client.key" 4096

  sudo sed 's/Click2Buy-Root-CA/click2buy-prod-host/' "$PKI_DIR/openssl.cnf" > /tmp/client_openssl.cnf

  sudo openssl req -new \
    -key "$PKI_DIR/client.key" \
    -out "$PKI_DIR/client.csr" \
    -config /tmp/client_openssl.cnf

  sudo openssl x509 -req \
    -in "$PKI_DIR/client.csr" \
    -CA "$PKI_DIR/PrivateCA.pem" \
    -CAkey "$PKI_DIR/PrivateCA.key" \
    -set_serial 01 \
    -out "$PKI_DIR/client.pem" \
    -days 3650 \
    -sha256 \
    -extfile "$PKI_DIR/v3.ext"

  sudo rm -f "$PKI_DIR/client.csr" /tmp/client_openssl.cnf
else
  echo "✅ client.pem already exists, skipping."
fi

sudo chmod 600 "$PKI_DIR"/*.key
sudo chmod 644 "$PKI_DIR"/*.pem

echo "--------------------------------------------------------"
echo "✅ PKI Generation Complete!"
echo "👉 Manual Step: Copy the content of $PKI_DIR/PrivateCA.pem into AWS IAM Roles Anywhere -> Trust Anchor."