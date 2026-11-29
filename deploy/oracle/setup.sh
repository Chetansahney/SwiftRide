#!/usr/bin/env bash
# One-time setup of the SwiftRide API on a fresh Ubuntu 24.04 server. Built for
# Oracle Cloud's Always Free Arm VM; works on any Ubuntu VPS.
#
#   sudo bash setup.sh <domain>
#
# <domain> is the API's web address, e.g. api.yourdomain.in, or for a quick
# start without buying one, the server's IP with dashes + .sslip.io
# (e.g. 140-238-1-2.sslip.io).
#
# It installs Node.js 22 (official build, checksum-checked) and Caddy (HTTPS
# certificates from Let's Encrypt, renewed automatically), runs the API as a
# locked-down service that restarts after a crash or reboot, adds 1 GB of swap
# as a safety net, and opens ports 80/443 in Oracle's default firewall.
# Safe to run again.
set -euo pipefail

DOMAIN="${1:?Usage: sudo bash setup.sh <domain>}"
REPO="${SWIFTRIDE_REPO:-https://github.com/Chetansahney/SwiftRide.git}"
BRANCH="${SWIFTRIDE_BRANCH:-main}"
APP_DIR=/opt/swiftride
ENV_FILE=/etc/swiftride/api.env
NODE_MAJOR=22
HERE="$(cd "$(dirname "$0")" && pwd)"

[ "$(id -u)" -eq 0 ] || { echo "Please run with sudo."; exit 1; }

echo "==> System packages"
export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y --no-install-recommends \
    ca-certificates curl gnupg git xz-utils build-essential python3 \
    debian-keyring debian-archive-keyring apt-transport-https \
    iptables-persistent netfilter-persistent unattended-upgrades

echo "==> Node.js ${NODE_MAJOR}"
case "$(uname -m)" in
    aarch64 | arm64) ARCH=arm64 ;;
    x86_64) ARCH=x64 ;;
    *) echo "Unsupported CPU: $(uname -m)"; exit 1 ;;
esac
if ! command -v node >/dev/null || [ "$(node -p 'process.versions.node.split(".")[0]')" != "$NODE_MAJOR" ]; then
    BASE="https://nodejs.org/dist/latest-v${NODE_MAJOR}.x"
    TMP="$(mktemp -d)"
    curl -fsSL "$BASE/SHASUMS256.txt" -o "$TMP/SHASUMS256.txt"
    FILE="$(grep -o "node-v[0-9.]*-linux-${ARCH}\.tar\.xz" "$TMP/SHASUMS256.txt" | head -1)"
    curl -fsSL "$BASE/$FILE" -o "$TMP/$FILE"
    (cd "$TMP" && grep " ${FILE}\$" SHASUMS256.txt | sha256sum -c -)
    tar -xJf "$TMP/$FILE" -C /usr/local --strip-components=1 --no-same-owner
    rm -rf "$TMP"
fi
echo "    node $(node --version), npm $(npm --version)"

echo "==> Caddy (HTTPS)"
if ! command -v caddy >/dev/null; then
    curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' | gpg --dearmor --yes -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
    curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' -o /etc/apt/sources.list.d/caddy-stable.list
    chmod o+r /usr/share/keyrings/caddy-stable-archive-keyring.gpg /etc/apt/sources.list.d/caddy-stable.list
    apt-get update -y
    apt-get install -y caddy
fi

echo "==> App code (${BRANCH})"
id swiftride >/dev/null 2>&1 || useradd --system --home-dir "$APP_DIR" --shell /usr/sbin/nologin swiftride
if [ ! -d "$APP_DIR/.git" ]; then
    mkdir -p "$APP_DIR"
    chown swiftride:swiftride "$APP_DIR"
    sudo -u swiftride git clone --quiet --branch "$BRANCH" "$REPO" "$APP_DIR"
fi
sudo -u swiftride HOME="$APP_DIR" bash -c "cd '$APP_DIR/Backend' && npm ci --omit=dev --no-audit --no-fund"

echo "==> Settings file"
mkdir -p /etc/swiftride
if [ ! -f "$ENV_FILE" ]; then
    install -m 600 -o root -g root "$HERE/api.env.example" "$ENV_FILE"
    echo "    Created $ENV_FILE from the template."
fi

echo "==> Service"
cat > /etc/systemd/system/swiftride-api.service <<'UNIT'
[Unit]
Description=SwiftRide API
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=swiftride
Group=swiftride
WorkingDirectory=/opt/swiftride/Backend
EnvironmentFile=/etc/swiftride/api.env
ExecStart=/usr/local/bin/node server.js
Restart=always
RestartSec=3
# Room for the face models (about 610 MB in use), restarted before it could
# starve the machine.
MemoryMax=1500M
# Lock it down: the API only needs to read its own code.
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
PrivateTmp=true
ReadWritePaths=/opt/swiftride

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable swiftride-api >/dev/null

echo "==> Web address ${DOMAIN}"
cat > /etc/caddy/Caddyfile <<CADDY
{
	# HTTP/3 needs UDP 443, which Oracle's firewall blocks by default.
	servers {
		protocols h1 h2
	}
}

${DOMAIN} {
	encode zstd gzip
	reverse_proxy 127.0.0.1:3000
}
CADDY
systemctl enable caddy >/dev/null
systemctl reload caddy 2>/dev/null || systemctl restart caddy

echo "==> Firewall: allow web traffic (ports 80 and 443)"
for port in 80 443; do
    iptables -C INPUT -p tcp -m state --state NEW --dport "$port" -j ACCEPT 2>/dev/null ||
        iptables -I INPUT 1 -p tcp -m state --state NEW --dport "$port" -j ACCEPT
done
netfilter-persistent save >/dev/null

echo "==> Swap (1 GB safety net)"
if ! swapon --show | grep -q '^/swapfile'; then
    [ -f /swapfile ] || fallocate -l 1G /swapfile
    chmod 600 /swapfile
    mkswap /swapfile >/dev/null
    swapon /swapfile
    grep -q '^/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi

if grep -Eq '^JWT_SECRET=.{32,}' "$ENV_FILE" && grep -Eq '^DB_CONNECT=.+' "$ENV_FILE"; then
    systemctl restart swiftride-api
    echo "==> Started. Local health check:"
    for _ in $(seq 1 30); do
        if curl -fsS http://127.0.0.1:3000/health; then echo; break; fi
        sleep 2
    done
else
    echo "==> Not started yet: put the secrets in $ENV_FILE, then run: sudo systemctl restart swiftride-api"
fi
echo "==> Done. The API will answer at https://${DOMAIN}"
