#!/usr/bin/env bash
#
# Renew Let's Encrypt certificates and reload Nginx.
# Add to crontab: 0 3 * * * /opt/opencti/renew-certs.sh >> /var/log/certbot-renew.log 2>&1
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

docker compose run --rm certbot certbot renew --quiet
docker compose exec nginx nginx -s reload
