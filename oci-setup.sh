#!/bin/bash
# 用法: bash oci-setup.sh <user_ocid> <tenancy_ocid>
set -e
apt-get update -qq && apt-get install -y -qq python3-venv openssl >/dev/null 2>&1
python3 -m venv ~/.oci-venv
~/.oci-venv/bin/pip install -q oci-cli
mkdir -p ~/.oci
openssl genrsa -out ~/.oci/oci_api_key.pem 2048 2>/dev/null
chmod 600 ~/.oci/oci_api_key.pem
openssl rsa -pubout -in ~/.oci/oci_api_key.pem -out ~/.oci/oci_api_key_public.pem 2>/dev/null
FP=$(openssl rsa -pubout -outform DER -in ~/.oci/oci_api_key.pem 2>/dev/null | openssl md5 -c | awk '{print $2}')
cat > ~/.oci/config <<EOF
[DEFAULT]
user=$1
fingerprint=$FP
tenancy=$2
region=ap-tokyo-1
key_file=~/.oci/oci_api_key.pem
EOF
echo "===公钥（加到甲骨文 API Keys）==="
cat ~/.oci/oci_api_key_public.pem
echo "===指纹==="
echo "$FP"
echo "===完成==="
