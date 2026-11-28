#!/usr/bin/env bash
# Update the server to the latest main and restart the API (a few seconds of
# downtime; the apps reconnect on their own).
#
#   sudo bash /opt/swiftride/deploy/oracle/deploy.sh
set -euo pipefail

APP_DIR=/opt/swiftride
BRANCH="${SWIFTRIDE_BRANCH:-main}"

[ "$(id -u)" -eq 0 ] || { echo "Please run with sudo."; exit 1; }

before="$(sudo -u swiftride git -C "$APP_DIR" rev-parse --short HEAD)"
sudo -u swiftride git -C "$APP_DIR" fetch --quiet origin "$BRANCH"
# Fast-forward only: the server's copy should never have its own changes.
sudo -u swiftride git -C "$APP_DIR" merge --ff-only --quiet "origin/$BRANCH"
after="$(sudo -u swiftride git -C "$APP_DIR" rev-parse --short HEAD)"
echo "==> Code: ${before} -> ${after}"

sudo -u swiftride HOME="$APP_DIR" bash -c "cd '$APP_DIR/Backend' && npm ci --omit=dev --no-audit --no-fund"
systemctl restart swiftride-api

for _ in $(seq 1 30); do
    if curl -fsS http://127.0.0.1:3000/health >/dev/null; then
        echo "==> API is up on ${after}"
        exit 0
    fi
    sleep 2
done
echo "==> The API didn't come back. Recent logs:"
journalctl -u swiftride-api -n 40 --no-pager
exit 1
