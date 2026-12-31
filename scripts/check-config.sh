#!/usr/bin/env bash
# Pre-deploy gate (run automatically by `make deploy`): required files + keys present, no
# placeholders, values sane, and cross-file consistency. (The host is Debian + Incus now; the
# legacy proxmox/answer.toml check below only fires if you actually kept that unattended-install file.)
set -uo pipefail
cd "$(git rev-parse --show-toplevel)" || exit 1
fail=0
ph='changeme|192\.168\.x\.x|tskey-auth-x|ACCOUNT_ID|example\.com|r2_access_key|r2_secret_key|cf_dns_token|replace-with|xxxxxxxx|<your|CHANGE_ME'
bad() { echo "  ✗ $*"; fail=1; }
# read KEY's value from an env file (strip inline comment, quotes, surrounding whitespace)
getenv() { grep -E "^$1=" "$2" 2>/dev/null | head -1 | cut -d= -f2- \
  | sed -E 's/[[:space:]]+#.*$//; s/^[[:space:]]*//; s/[[:space:]]*$//; s/^"//; s/"$//'; }

echo "▶ required files (copy from the .example)"
for pair in \
  "docker/.env.example=docker/.env" \
  "ansible/group_vars/all.example.yml=ansible/group_vars/all.yml" \
  "ansible/inventory.example.yml=ansible/inventory.yml"; do
  ex="${pair%%=*}"; real="${pair##*=}"
  if [ -f "$real" ]; then echo "  ✓ $real"; else bad "MISSING $real   (cp $ex $real)"; fi
done

echo "▶ required keys present"
if [ -f docker/.env ]; then
  while IFS= read -r k; do grep -qE "^$k=" docker/.env || bad ".env missing key: $k"; done \
    < <(grep -hE "^[A-Z0-9_]+=.*($ph)" docker/.env.example | grep -oE '^[A-Z0-9_]+')
fi
if [ -f ansible/group_vars/all.yml ]; then
  while IFS= read -r k; do grep -qE "^$k:" ansible/group_vars/all.yml || bad "all.yml missing var: $k"; done \
    < <(grep -oE '^[a-z_]+:' ansible/group_vars/all.example.yml | tr -d ':')
fi
if [ -f ansible/inventory.yml ]; then
  # incus_apps, not app_name: the inventory moved to a list of apps and inventory.example.yml shows
  # app_name commented out as legacy, so this check could never pass again — three stale failures
  # meant `make deploy` refused, the gate got bypassed in practice, and it then failed to catch a
  # real drift (ts_serve_routes and tunnel_enabled missing from all.example.yml).
  for v in nvr_disk_device nvr_mount incus_apps; do
    grep -qE "$v" ansible/inventory.yml || bad "inventory.yml missing: $v"
  done
fi

# The homelab tunnel needs two gitignored files that nothing else checks for. Without this, a fresh
# clone passes the gate and then dies mid-play — after the host has already been reconfigured.
if [ -f ansible/group_vars/all.yml ] && grep -qE '^tunnel_enabled:[[:space:]]*true' ansible/group_vars/all.yml; then
  for f in cloudflare/ingress.yml cloudflare/homelab-private.json; do
    [ -f "$f" ] || bad "tunnel_enabled: true but $f is missing (see cloudflare/README.md)"
  done
  for v in tunnel_connector_ip tunnel_connector_gateway tunnel_origins tunnel_health_url; do
    grep -qE "^[[:space:]]*$v:" ansible/inventory.yml || \
      bad "tunnel_enabled: true but inventory.yml is missing $v"
  done
fi

echo "▶ no leftover placeholders"
for f in docker/.env ansible/group_vars/all.yml ansible/inventory.yml; do
  [ -f "$f" ] || continue
  # skip fully-commented lines (e.g. a B2 key kept as a fallback)
  if grep -HnEi "$ph" "$f" | grep -vE ':[0-9]+:[[:space:]]*#'; then fail=1; fi
done

echo "▶ value sanity"
if [ -f docker/.env ]; then
  # shellcheck source=/dev/null
  if ! ( set -a; . docker/.env ) >/dev/null 2>&1; then
    bad ".env doesn't source cleanly — a value has spaces/\$/backticks (use hex: openssl rand -hex 24)"
  fi
  ic=$(grep -E '^[A-Z0-9_]+=.*[[:space:]]#' docker/.env | cut -d= -f1 | tr '\n' ' ')
  [ -z "$ic" ] || bad ".env: move the trailing '# comment' to its own line (podman reads it as part of the value): $ic"
  cp=$(getenv FRIGATE_CAM_PASS docker/.env)
  if [ -n "$cp" ] && [ "$cp" != "changeme" ] && ! printf '%s' "$cp" | grep -qE '^[A-Za-z0-9]+$'; then
    bad "FRIGATE_CAM_PASS must be alphanumeric only (Reolink RTMP bug)"
  fi
  ae=$(getenv ACME_EMAIL docker/.env)
  case "$ae" in "" | *@*.*) : ;; *) bad "ACME_EMAIL doesn't look like an email: $ae" ;; esac
fi

echo "▶ cross-file consistency"
if [ -f docker/.env ] && [ -f ansible/group_vars/all.yml ]; then
  he=$(getenv HA_IP docker/.env); hm=$(getenv FRIGATE_MQTT_HOST docker/.env)
  hg=$(grep -E '^ha_ip:' ansible/group_vars/all.yml | sed -E 's/^ha_ip:[[:space:]]*//; s/[[:space:]]*#.*//; s/"//g')
  if [ -n "$he" ] && ! printf '%s' "$he" | grep -q 'x\.x'; then
    [ "$he" = "$hm" ] || bad "HA_IP ($he) != FRIGATE_MQTT_HOST ($hm) — both are the HA container (runs Mosquitto)"
    [ "$he" = "$hg" ] || bad "HA_IP ($he, .env) != ha_ip ($hg, group_vars) — keep them equal"
  fi
fi

echo "▶ proxmox unattended answer (only if you use it)"
if [ -f proxmox/answer.toml ]; then
  for kv in 'root_password|root_password_hashed' mailto fqdn; do
    grep -qE "^[[:space:]]*($kv)" proxmox/answer.toml || bad "answer.toml missing: $kv"
  done
  if grep -vE '^[[:space:]]*#' proxmox/answer.toml | grep -qiE 'CHANGE_ME|changeme'; then
    bad "answer.toml still has a placeholder (on a non-comment line)"
  fi
else
  echo "  • manual install (no answer.toml) — skip"
fi

if [ -f tailscale/acl.hujson ]; then
  grep -qE 'example\.com|192\.168\.x' tailscale/acl.hujson && bad "tailscale/acl.hujson still has placeholder login/CIDR"
else
  echo "  i  copy tailscale/acl.hujson.example -> tailscale/acl.hujson, then paste into Tailscale (generic policy — nothing to fill)"
fi
echo
if [ "$fail" = 0 ]; then echo "✅ config complete — safe to deploy"; else echo "❌ fix the above before deploying"; fi
exit "$fail"
