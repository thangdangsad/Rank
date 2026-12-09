#!/usr/bin/env bash
# Chạy app local + gắn Cloudflare Tunnel. Dùng: ./run-local.sh
set -euo pipefail
cd "$(dirname "$0")"
set -a; source .env; set +a
mkdir -p "$(dirname "$DB_PATH")"

go run . &
APP=$!
trap 'kill $APP 2>/dev/null' EXIT
sleep 2

if [ -n "${TUNNEL_TOKEN:-}" ]; then
  cloudflared tunnel run --token "$TUNNEL_TOKEN"
else
  cloudflared tunnel --url "http://localhost:${PORT}"
fi
