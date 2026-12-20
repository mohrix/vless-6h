#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

export SERVER_IP="${SERVER_IP:?}"
export SNI_HOST="${SNI_HOST:-www.i.ytimg.com}"

bash scripts/generate.sh

git add output/vless.txt config/server.rendered.json config/client.rendered.json
git diff --cached --quiet || git commit -m "rotate vless ($(date -u +%FT%TZ))"
git push
