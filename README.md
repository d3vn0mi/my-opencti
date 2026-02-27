# my-opencti

Personal [OpenCTI](https://github.com/OpenCTI-Platform/opencti) deployment for **opencti.d3vn0mi.com**, hosted on a DigitalOcean droplet.

## Architecture

```
Internet
   │
   ▼
┌──────────┐
│  Nginx   │ :443 (TLS) / :80 → 301
└────┬─────┘
     │ proxy_pass
     ▼
┌──────────┐     ┌───────────────┐     ┌─────────┐
│ OpenCTI  │────▶│ Elasticsearch │     │  MinIO   │
│ Platform │────▶│   (search)    │     │  (S3)    │
│  :8080   │     └───────────────┘     └─────────┘
│          │────▶┌───────────────┐
│          │     │    Redis      │
│          │     │   (cache)     │
│          │     └───────────────┘
│          │────▶┌───────────────┐
│          │     │  RabbitMQ     │
└────┬─────┘     │  (queue)      │
     │           └───────────────┘
     ▼
┌──────────┐
│ Workers  │ ×3
└──────────┘
```

## Prerequisites

- **DigitalOcean droplet**: Ubuntu 22.04+, minimum **4 vCPUs / 16 GB RAM / 150 GB disk**
  (the 16 GB RAM is important — Elasticsearch alone needs 4 GB heap)
- **DNS**: An A record pointing `opencti.d3vn0mi.com` to the droplet's public IP

## Quick Start

### 1. Create the droplet

In the DigitalOcean dashboard, create a droplet:
- **Image**: Ubuntu 24.04 LTS
- **Size**: 4 vCPU / 16 GB RAM / 160 GB SSD (`s-4vcpu-16gb-320gb-intel` or similar)
- **Region**: your preferred region
- **Auth**: SSH key (recommended)

### 2. Point DNS

Add an **A record** in your DNS provider:

```
opencti.d3vn0mi.com → <DROPLET_PUBLIC_IP>
```

Wait for propagation (usually a few minutes).

### 3. Deploy

SSH into the droplet and run:

```bash
# Clone this repo
git clone https://github.com/d3vn0mi/my-opencti.git /opt/opencti
cd /opt/opencti

# Create your environment file
cp .env.example .env

# (Optional) Edit .env to customize email, passwords, etc.
# If you leave the <CHANGE_ME_*> placeholders, setup.sh will
# auto-generate strong random passwords for you.
nano .env

# Run the setup script
sudo bash setup.sh
```

The script will:
1. Install Docker
2. Set the `vm.max_map_count` kernel parameter for Elasticsearch
3. Configure the firewall (SSH + HTTP + HTTPS)
4. Auto-generate any secrets left as placeholders
5. Obtain a Let's Encrypt SSL certificate for `opencti.d3vn0mi.com`
6. Start the full OpenCTI stack

### 4. Access OpenCTI

Open **https://opencti.d3vn0mi.com** in your browser.

Default credentials are in your `.env` file (`OPENCTI_ADMIN_EMAIL` / `OPENCTI_ADMIN_PASSWORD`).

First startup takes 5-10 minutes while Elasticsearch initializes.

## Operations

```bash
cd /opt/opencti

# Check status
docker compose ps

# View platform logs
docker compose logs -f opencti

# Restart a service
docker compose restart opencti

# Stop everything
docker compose down

# Start everything
docker compose up -d

# Update to latest images
docker compose pull && docker compose up -d
```

## SSL Certificate Renewal

The `certbot` container handles automatic renewal. For manual renewal or to set up a cron:

```bash
# Add to crontab (runs daily at 3 AM)
sudo crontab -e
# 0 3 * * * /opt/opencti/renew-certs.sh >> /var/log/certbot-renew.log 2>&1
```

## File Structure

```
.
├── docker-compose.yml      # Full stack definition
├── .env.example            # Template — copy to .env
├── .gitignore              # Excludes .env and cert data
├── nginx/
│   └── conf.d/
│       └── opencti.conf    # Nginx reverse proxy + TLS config
├── rabbitmq.conf           # RabbitMQ tuning
├── setup.sh                # One-shot droplet provisioning script
├── renew-certs.sh          # Certificate renewal helper
└── README.md
```
