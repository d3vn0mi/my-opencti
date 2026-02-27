#!/usr/bin/env bash
#
# OpenCTI DigitalOcean Droplet Setup Script
#
# This script provisions a fresh Ubuntu droplet with Docker, configures the
# environment, obtains an SSL certificate via Let's Encrypt, and starts the
# OpenCTI stack behind an Nginx reverse proxy.
#
# Usage:
#   1. SSH into your droplet
#   2. Clone this repo into /opt/opencti (or wherever you like)
#   3. Copy .env.example to .env and fill in your secrets
#   4. Run: sudo bash setup.sh
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

###############################################################################
# Helpers
###############################################################################

info()  { echo -e "\033[1;34m[INFO]\033[0m  $*"; }
ok()    { echo -e "\033[1;32m[OK]\033[0m    $*"; }
err()   { echo -e "\033[1;31m[ERROR]\033[0m $*" >&2; }

###############################################################################
# Pre-flight checks
###############################################################################

if [[ $EUID -ne 0 ]]; then
  err "This script must be run as root (use sudo)."
  exit 1
fi

if [[ ! -f .env ]]; then
  err ".env file not found. Copy .env.example to .env and fill in your values first."
  exit 1
fi

# shellcheck disable=SC1091
source .env

if [[ -z "${DOMAIN:-}" ]]; then
  err "DOMAIN is not set in .env"
  exit 1
fi

if [[ -z "${CERTBOT_EMAIL:-}" ]]; then
  err "CERTBOT_EMAIL is not set in .env"
  exit 1
fi

###############################################################################
# 1. System updates & dependencies
###############################################################################

info "Updating system packages..."
apt-get update -qq
apt-get upgrade -y -qq
ok "System updated."

###############################################################################
# 2. Install Docker (if not present)
###############################################################################

if ! command -v docker &>/dev/null; then
  info "Installing Docker..."
  apt-get install -y -qq ca-certificates curl gnupg
  install -m 0755 -d /etc/apt/keyrings
  curl -fsSL https://download.docker.com/linux/ubuntu/gpg | gpg --dearmor -o /etc/apt/keyrings/docker.gpg
  chmod a+r /etc/apt/keyrings/docker.gpg

  echo \
    "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu \
    $(. /etc/os-release && echo "$VERSION_CODENAME") stable" | \
    tee /etc/apt/sources.list.d/docker.list > /dev/null

  apt-get update -qq
  apt-get install -y -qq docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
  systemctl enable docker
  systemctl start docker
  ok "Docker installed."
else
  ok "Docker already installed."
fi

###############################################################################
# 3. Set Elasticsearch kernel parameter
###############################################################################

info "Setting vm.max_map_count for Elasticsearch..."
sysctl -w vm.max_map_count=262144
if ! grep -q "vm.max_map_count" /etc/sysctl.conf; then
  echo "vm.max_map_count=262144" >> /etc/sysctl.conf
fi
ok "Kernel parameter set."

###############################################################################
# 4. Configure firewall (ufw)
###############################################################################

if command -v ufw &>/dev/null; then
  info "Configuring firewall..."
  ufw allow OpenSSH
  ufw allow 80/tcp
  ufw allow 443/tcp
  ufw --force enable
  ok "Firewall configured (SSH, HTTP, HTTPS)."
fi

###############################################################################
# 5. Generate secrets if still using placeholders
###############################################################################

generate_password() {
  openssl rand -base64 24 | tr -d '/+=' | head -c 32
}

if grep -q '<CHANGE_ME' .env; then
  info "Generating random secrets for placeholder values in .env..."
  ADMIN_TOKEN=$(cat /proc/sys/kernel/random/uuid)

  sed -i "s|<CHANGE_ME_minio_password>|$(generate_password)|g" .env
  sed -i "s|<CHANGE_ME_rabbitmq_password>|$(generate_password)|g" .env
  sed -i "s|<CHANGE_ME_admin_password>|$(generate_password)|g" .env
  sed -i "s|<CHANGE_ME_generate_uuidv4>|${ADMIN_TOKEN}|g" .env
  sed -i "s|<CHANGE_ME_healthcheck_key>|$(generate_password)|g" .env

  ok "Secrets generated. Review your .env file to note the admin password."
  # Re-source after generation
  # shellcheck disable=SC1091
  source .env
fi

###############################################################################
# 6. Obtain SSL certificate (initial bootstrap)
###############################################################################

if [[ ! -d "/etc/letsencrypt/live/${DOMAIN}" ]] && \
   ! docker volume inspect xtm_certbot-etc &>/dev/null 2>&1; then

  info "Obtaining initial SSL certificate for ${DOMAIN}..."

  # Start a temporary nginx for the ACME challenge
  mkdir -p /tmp/certbot-webroot

  # Use a standalone certbot container
  docker run --rm \
    -p 80:80 \
    -v "$(pwd)/certbot-etc:/etc/letsencrypt" \
    -v "$(pwd)/certbot-var:/var/lib/letsencrypt" \
    certbot/certbot:latest \
    certonly --standalone \
    --non-interactive --agree-tos \
    --email "${CERTBOT_EMAIL}" \
    -d "${DOMAIN}"

  # Copy certs into a docker volume so the compose stack can use them
  docker volume create xtm_certbot-etc || true
  docker volume create xtm_certbot-var || true

  # Copy from local certbot dirs to docker volumes
  docker run --rm \
    -v "$(pwd)/certbot-etc:/source:ro" \
    -v "xtm_certbot-etc:/dest" \
    alpine sh -c "cp -a /source/. /dest/"

  docker run --rm \
    -v "$(pwd)/certbot-var:/source:ro" \
    -v "xtm_certbot-var:/dest" \
    alpine sh -c "cp -a /source/. /dest/"

  ok "SSL certificate obtained for ${DOMAIN}."
else
  ok "SSL certificate already exists."
fi

###############################################################################
# 7. Launch OpenCTI stack
###############################################################################

info "Starting OpenCTI stack..."
docker compose up -d
ok "OpenCTI stack started."

echo ""
echo "============================================"
echo "  OpenCTI deployment complete!"
echo "============================================"
echo ""
echo "  URL:    https://${DOMAIN}"
echo "  Admin:  ${OPENCTI_ADMIN_EMAIL}"
echo ""
echo "  NOTE: First startup may take 5-10 minutes"
echo "  while Elasticsearch initializes and OpenCTI"
echo "  loads default datasets."
echo ""
echo "  Check status:  docker compose ps"
echo "  View logs:     docker compose logs -f opencti"
echo "============================================"
