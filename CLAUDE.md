# CLAUDE.md — repo conventions

Single-host home server on **Debian 13 + Incus** (migrated off Proxmox — see `docs/decisions.md` D14; tailnet name is still `pve`), provisioned with Ansible. Runs today: two podman-capable Incus containers — **gondola** (grocery-tracker) + **den** (den-hearth, which merged the former scout/reel/subtitles/remux services; plus den-edge, den-atlas, den-embed, den-mcp — holds the shared iGPU), each self-provisioned by its own repo — **cloudflared**, a dedicated connector container for the tunnel, and **atvloadly**, which keeps Den signed on the Apple TV. The two app container *shells* are described in `incus_apps` (inventory); `incus_app` both creates and **reconciles** them — omitting a key there means "the box is right", so adding `limits` to an app enforces them on the next play (always `--check --diff` first). Planned: Frigate (NVR) + Home Assistant (also the Apple Home bridge) + Caddy; Scrypted is an optional extra, **off by default**.

## Hard rules
- **This repo is public. Never commit secrets.** Real values come from a Bitwarden note (`homelab-env`) → `docker/.env`, or HA `secrets.yaml`. Use `{FRIGATE_*}` (Frigate), `!secret` (HA), `{env.*}` (Caddy), `${VAR}` (shell/`.env`). Only `.env.example` (placeholders) is committed.
- **`docs/` is gitignored** — planning/decisions live there locally and must NOT be pushed.
- Don't add real IPs/passwords to tracked files; placeholders are `192.168.x.x` / `changeme`.

## Validate before committing
```
make validate     # yamllint + ansible-lint (camera stack is podman-Quadlet — units validate at deploy)
make hooks        # install the local pre-commit hook (.githooks/)
```
The pre-commit hook skips tools that aren't installed; GitHub Actions (`.github/workflows/ci.yml`) runs the full set (public repo = free unlimited CI).

## Architecture (see docs/decisions.md locally for the "why")
- Host = plain Debian 13 + Incus (`incus-base`; **containers only — no qemu ever**, since HA is now a container too, not a VM). Guests on an **lvm-thin** pool (VG `pve`/thinpool `data`, snapshots via `incus snapshot`), bridged onto `vmbr0` for LAN IPs. Ansible: `incus_host` + `host_hardening` + `incus_app` roles.
- Containers run **rootful podman-in-Incus** (`security.nesting` + syscall intercepts), AppArmor-**confined** (only works on the Debian kernel; the proxmox kernel needed `apparmor=unconfined`).
- Future camera stack = an **unprivileged Incus container with an Incus `gpu` device** (QuickSync), running **rootful podman + Quadlet** (units in `docker/quadlet/`, provisioned by `docker/provision-cameras.sh` — same shape as gondola/den, no docker-compose). HA = **Home Assistant Container** + Mosquitto (podman + Quadlet) in its own Incus container — config-as-code in `homeassistant/`, provisioned by `homeassistant/provision-ha.sh`, recorder DB on the NVMe (not a HAOS VM → box stays `incus-base`). CX820 main is H.265 → recorded raw, nothing is transcoded. Apple Home comes from HA's HomeKit integration (`homeassistant/README.md`); Scrypted is opt-in via `compose_profiles: [scrypted]`, only for talkback from Apple Home or HKSV of the H.265 camera. `docker/frigate/config.yml` only seeds a new install: the live copy holds UI edits.
- den's 40 GB disk fills up with caches that have a ceiling (worst case ~26 GB, see `disk_gb` in `ansible/inventory.example.yml`). Don't investigate or grow it unless it passes 30 GB used.
- ext4 (not ZFS); backups = restic → Cloudflare R2 (HA state, per `restic_backup`; each app does its own offsite) + `incus export` → NVMe (local; the vzdump replacement).

## Manual steps (not automated)
BIOS, Omada, Debian install, `incus admin init`, HA integrations + HomeKit pairing (`homeassistant/README.md`). The rest is documented in `docs/` (local).
