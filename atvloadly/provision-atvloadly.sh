#!/usr/bin/env bash
# Provision atvloadly (rootful podman + Quadlet) INSIDE the Incus `atvloadly` container. Idempotent; run as
# root from a synced copy of this directory. The atvloadly_container Ansible role creates the container.
set -euo pipefail
SRC="$(cd "$(dirname "$0")" && pwd)"
APP=/opt/atvloadly

echo "atvloadly: packages"
apt-get update -qq
apt-get install -y -qq podman catatonit netavark aardvark-dns avahi-daemon dbus
systemctl enable --now avahi-daemon

echo "atvloadly: config"
install -d -m 0700 "$APP" "$APP/data"
install -m 0644 "$SRC/config.yaml" "$APP/config.yaml"
# Seeded once, because the web page writes this file. Refresh from 3 days before expiry instead of the
# default 1, so a night when the TV or Apple is unreachable is not the last chance. It tries every half
# hour between 03:00 and 06:30.
[ -f "$APP/data/settings.json" ] ||
  install -m 0600 /dev/stdin "$APP/data/settings.json" <<<'{"task": {"advance_days": 3}}'

echo "atvloadly: unit"
install -d /etc/containers/systemd
install -m 0644 "$SRC/quadlet/atvloadly.container" /etc/containers/systemd/
systemctl daemon-reload
systemctl restart atvloadly.service || { journalctl -u atvloadly.service -n 30 --no-pager; exit 1; }

for _ in $(seq 30); do
  curl -fsS -o /dev/null http://127.0.0.1:5533/ && { echo "atvloadly: up"; exit 0; }
  sleep 2
done
echo "atvloadly: ERROR: the web page does not answer"
journalctl -u atvloadly.service -n 30 --no-pager
exit 1
