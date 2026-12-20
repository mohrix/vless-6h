#!/data/data/com.termux/files/usr/bin/bash
# scripts/generate.sh — keygen, render configs, emit vless:// URL
set -euo pipefail

SERVER_IP="${SERVER_IP:?SERVER_IP is required}"
SNI_HOST="${SNI_HOST:-www.i.ytimg.com}"

# 1. Fresh credentials every run
UUID=$(xray uuid)
KEYS=$(xray x25519)

# 2. Extract private key — matches "Private key:" and "PrivateKey:"
PRIVATE_KEY=$(printf '%s\n' "$KEYS" | awk -F': *' '
  tolower($0) ~ /private[[:space:]]*key/ { print $2; exit }
' | tr -d '[:space:]')

# 3. Extract public key — matches "Public key:", "Password (PublicKey):", "Password:"
PUBLIC_KEY=$(printf '%s\n' "$KEYS" | awk -F': *' '
  tolower($0) ~ /public[[:space:]]*key|password/ { print $2; exit }
' | tr -d '[:space:]')

# 4. Verify — dump raw output if extraction failed
if [[ -z "$PRIVATE_KEY" || -z "$PUBLIC_KEY" ]]; then
  echo "فشل استخراج المفاتيح من مخرجات xray x25519:" >&2
  printf '%s\n' "$KEYS" >&2
  echo "الإصدار: $(xray version | head -n1)" >&2
  exit 1
fi

SHORT_ID=$(openssl rand -hex 8)

# 5. Pre-flight SNI probe — fall back to YouTube if ytimg is unreachable
if ! timeout 5 openssl s_client -connect "${SNI_HOST}:443" -servername "${SNI_HOST}" \
      </dev/null 2>/dev/null | grep -q "Verify return code"; then
  echo "SNI ${SNI_HOST} غير متاح — تحويل إلى www.youtube.com" >&2
  SNI_HOST="www.youtube.com"
fi

mkdir -p config output

# 6. Render server config
python3 - "$UUID" "$PRIVATE_KEY" "$SHORT_ID" "$SNI_HOST" <<'PY'
import json, sys, pathlib
uuid_, priv, sid, sni = sys.argv[1:5]
t = json.loads(pathlib.Path("config/server.json").read_text())
i = t["inbounds"][0]
i["settings"]["clients"][0]["id"] = uuid_
i["streamSettings"]["realitySettings"]["privateKey"] = priv
i["streamSettings"]["realitySettings"]["shortIds"] = [sid]
i["streamSettings"]["realitySettings"]["dest"] = f"{sni}:443"
i["streamSettings"]["realitySettings"]["serverNames"] = [sni]
pathlib.Path("config/server.rendered.json").write_text(json.dumps(t, indent=2))
PY

# 7. Render client config
python3 - "$SERVER_IP" "$UUID" "$PUBLIC_KEY" "$SHORT_ID" "$SNI_HOST" <<'PY'
import json, sys, pathlib
ip, uuid_, pbk, sid, sni = sys.argv[1:6]
t = json.loads(pathlib.Path("config/client.json").read_text())
v = t["outbounds"][0]["settings"]["vnext"][0]
v["address"] = ip
v["users"][0]["id"] = uuid_
r = t["outbounds"][0]["streamSettings"]["realitySettings"]
r["serverName"] = sni
r["publicKey"] = pbk
r["shortId"] = sid
pathlib.Path("config/client.rendered.json").write_text(json.dumps(t, indent=2))
PY

# 8. Emit vless:// URL — one line, nothing else
URL="vless://${UUID}@${SERVER_IP}:443?encryption=none&flow=xtls-rprx-vision&security=reality&sni=${SNI_HOST}&fp=chrome&pbk=${PUBLIC_KEY}&sid=${SHORT_ID}&type=tcp&headerType=none#YT-Reality-6h"
printf '%s\n' "$URL" > output/vless.txt

# 9. Sanity check — the URL must parse
python3 - "$URL" <<'PY'
import sys, urllib.parse
u = urllib.parse.urlparse(sys.argv[1])
assert u.scheme == "vless" and u.username and u.hostname
print("OK:", u.hostname, "sni=", urllib.parse.parse_qs(u.query)["sni"][0])
PY

# 10. Xray config validation
xray run -test -c config/server.rendered.json | tail -n1
xray run -test -c config/client.rendered.json | tail -n1

echo "انتهى — الرابط صالح حتى $(date -u -d '+6 hours' +%FT%TZ)"
