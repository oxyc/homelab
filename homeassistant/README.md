# Home Assistant — config as code

Version-controlled HA config. Scope: **the cameras (Reolink + Frigate), Apple Home, Matter, and power and internet
outages**. No Zigbee.
Not deployed yet: nothing below has run on the real hardware.

## What's in here
- `configuration.yaml` — wires in `packages/`, trusts Caddy as a proxy, puts the recorder on the NVMe.
- `packages/cameras.yaml` — doorbell and person notifications.
- `packages/monitoring.yaml` — self-monitoring → phone: backup dead-man's switch, a generic
  alert webhook (smartd + the host's systemd/restic alerts call it), and a single notify target.
- `packages/utilities.yaml` — messages when the power goes out at home, when the UPS is nearly empty and when the
  power is back (step 8), when more than 100 homes in the area lose power, and when the internet is back after
  5 minutes or more (the first two integrations from step 7).
- `secrets.yaml.example` — copy to `secrets.yaml` (gitignored) and fill in; the provisioner needs it.
- `quadlet/`, `mosquitto.conf`, `provision-ha.sh` — HA and Mosquitto as podman containers.

## How it's delivered
`ansible-playbook site.yml --tags ha` (`ha_enabled: true`) creates the container and runs
`provision-ha.sh`. `configuration.yaml` and `secrets.yaml` are copied only on the first run;
`packages/` is refreshed every time.

## What stays manual (UI, once)

HA runs as a plain container, so it has no add-on store. Integrations from others, such as Frigate's, come from
Settings > Marketplace (HACS, built in since 2026.11). Do these in order:

1. **Reolink** (built in): add each camera by IP and name the devices `Doorbell` and `Front yard`, which
   `packages/cameras.yaml` expects. It works with the cameras cut off from the internet.
2. **Apple Home**: see below. Do it before adding Frigate, or HA offers Frigate's cameras to Apple Home too.
3. **MQTT** (built in): broker `127.0.0.1`, port 1883, no login.
4. **Frigate**: install its integration from the Marketplace. URL `http://<cameras IP>:8971`, with a user made in
   Frigate. In the integration's options (shown only with
   advanced mode on in your HA user profile) set the RTSP URL template to `rtsp://<FRIGATE_RTSP_USER>:<FRIGATE_RTSP_PASSWORD>@<cameras IP>:8554/{{ name }}`.
5. **Phone**: install the HA app and allow location, for everyone who lives here: a person at the door is only
   reported when nobody is home, or at night. Then replace `notify.notify` with your `notify.mobile_app_<device>` in
   `packages/cameras.yaml` and `packages/monitoring.yaml`.
6. **Matter** (water heater, leak sensors): they are in Apple Home already and can stay there. Bringing them
   into HA needs a separate [Matter server](https://github.com/matter-js/matterjs-server) container that
   can reach the IoT network.
7. **UTE and Antel**: in the Marketplace, choose **Add from link** for each of these (it asks you to connect a GitHub
   account). Add them with HA in English: the entity names follow its language, and `packages/utilities.yaml` expects
   the English ones.
   - [ha-ute-outages](https://github.com/oxyc/ha-ute-outages): choose Punta Ballena.
   - [ha-internet-outage-log](https://github.com/oxyc/ha-internet-outage-log): keep the fibre modem on the UPS, or a
     power cut at home is logged as an internet outage.
   - [ha-ute-usage](https://github.com/oxyc/ha-ute-usage): sign in to UTE, then add its *punta*, *llano* and *valle*
     as grid consumption under Settings > Dashboards > Energy. HA stores the UTE password unencrypted.
8. **UPS** (built in, "Network UPS Tools"): first run the playbook with `--tags host` and both `ups_enabled` and
   `ha_enabled` true. Then add it with the host's LAN IP, port 3493, no user or password. Then pull the UPS's wall plug for a minute: a message comes after 30 seconds, and another one
   5 minutes after the plug is back.

Host alerts need no setup: `host_hardening` POSTs to `http://<ha-ip>:8123/api/webhook/homelab_alert`
(SMART/temperature) and the restic timer to `.../homelab_backup_ok`.

## Apple Home

HA is the HomeKit bridge for the cameras. Recording to iCloud (HomeKit Secure Video) needs a home hub
(Apple TV or HomePod) in the house and an iCloud+ plan. Without a hub you get live view at home only.

1. On the **cameras**: Interframe Space 1x on both, H.264 on the doorbell's main stream.
2. In HA, on the **Doorbell** device:
   - Enable `Clear`, the full-quality stream (off by default).
   - Turn off every motion-type sensor except `Person` (Motion, Vehicle, Animal, Package…). Recording starts
     on one sensor only, and with several enabled HA picks which.
   - Add a helper (Settings > Devices & services > Helpers > Template > Event), because Apple Home only rings
     for an *event* and Reolink's press is a `Visitor` sensor. Device class `Doorbell`, device `Doorbell`,
     event types `{{ ['ring'] }}`, event type
     `{{ 'ring' if is_state('binary_sensor.doorbell_visitor', 'on') else none }}`. HA logs an "invalid
     event_type" line whenever the sensor goes off again; that is harmless.
3. Add the **HomeKit Bridge** integration and choose only the `Camera` domain. HA creates one entry per camera,
   each with its own pairing code under Notifications. Keep `Doorbell Clear` and `Front yard Fluent` (the 4K
   stream is H.265, which HomeKit does not take). Delete the other camera entries, and `HASS Bridge` unless
   you want more than cameras in Apple Home.
4. On the Doorbell entry: Configure > **Camera mode: HomeKit Secure Video (H.264 recording)**, native H.264
   on, audio on. This setting exists only in the UI.
5. Pair both in the Home app, then turn on recording for the doorbell there.

Not possible this way: talking back from Apple Home (use the Reolink app, or Frigate's page over HTTPS), and
recording the 4K camera to iCloud (Frigate records it). Scrypted does both: `compose_profiles: [scrypted]`.

## Backups
Everything reproducible-from-code lives here; the rest is HA's own backup, which goes to the SMB share in
the cameras container and from there to Cloudflare R2 (`restic_backup`).
