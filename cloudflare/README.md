# Cloudflare — the homelab tunnel

One mixed-policy tunnel for the homelab: Den Web, the static Den TV UI and cast are public; device endpoints carry their own
authority; add-on APIs and future Home Assistant are protected by Access. The policy boundary is each
hostname, not the tunnel (see *The rules worth keeping*).
Designed in [oxyc/den#15](https://github.com/oxyc/den/issues/15); this directory is the homelab half.

Gondola's tunnel is not described here — it belongs to `grocery-tracker` and is managed by its own
Terraform. There are two `cloudflared` connectors estate-wide: Gondola's and this homelab connector.
They remain separate credential and deploy failure domains; public-versus-private is not the reason.

## Files

| | |
|---|---|
| `access.example.json` → `access.json` *(gitignored)* | desired state: hostnames, Access, cache rules and rate limits |
| `ingress.example.yml` → `ingress.yml` *(gitignored)* | cloudflared's own config: which hostname reaches which LAN service |
| `apply.sh` | converges Cloudflare on `access.json` |
| `homelab-private.json` *(gitignored)* | the tunnel's credential — also keep a copy in your password manager |

The tunnel is installed by `ansible/roles/cloudflare_tunnel` (`--tags tunnel`) as a pinned binary in a
small unprivileged Incus container. Its stable LAN IP is deliberately different from the host running
Tailscale Serve. That lets den-edge accept `CF-Connecting-IP` from the connector without granting a
Tailscale request the same authority. The host bridge firewall permits the connector to reach only the
declared Den origin ports and blocks lateral private-network access.

```bash
CF_TOKEN_FILE=~/.cf-token cloudflare/apply.sh            # show differences, change nothing
CF_TOKEN_FILE=~/.cf-token cloudflare/apply.sh --apply    # create what is missing
```

The source-address migration is ordered to keep the public site up: Ansible starts the dedicated
connector as a second replica, checks its service, then stops and removes the obsolete host unit. After
confirming Den sees the connector's address as the peer, set den-edge's trust list to the host's ordinary
proxy address plus the connector's Cloudflare-only address, for example:

```text
EDGE_TRUSTED_PROXIES=<host IP>,cf:<connector IP>
```

The role leaves the old host unit and config installed but stopped for rollback. Before the trust change,
rollback is simply `systemctl enable --now cloudflared-private.service` on the host. After the trust
change, restore the old bare host address before moving traffic back; never mark the shared host
source as `cf:`.

`apply.sh` never deletes. `MISMATCH` and `UNEXPECTED` are reported for a human, because the blast
radius of a wrong delete here is "a service is silently public" or "nobody can log in". Cache and rate
rules, and zone settings, are converged in place because their narrow match is recorded here.

## Why this exists

The first time this was set up it was a pile of `curl` calls in a shell, recorded nowhere. That is
the same failure that left den's nightly export timer, its systemd units and the `tailscale serve`
routes existing only on the box — each found months later by accident. Six months from now the
question will be *"why does one of these hostnames skip the login?"*, and the answer needs to be in
git rather than in someone's memory.

## The rules worth keeping

**One label under the zone.** Cloudflare's free Universal SSL covers the apex and one level only, so
`x.y.example.com` fails TLS at the edge without Advanced Certificate Manager. Deep names are fine for
LAN-only services behind Caddy, since Let's Encrypt DNS-01 does not care. That gives a rule with a
useful side effect: **the name tells you whether something is exposed.**

**The Access boundary is a hostname, never a path.** A path-prefix bypass fails *open* — add a route
later and it silently lands on the wrong side of a glob, or a trailing slash or percent-encoding edge
case moves it. A hostname cannot drift like that. The one path rule in `ingress.yml` (`^/p/…` on the
play host) is the opposite shape: it *allowlists*, so getting it wrong denies a ticket rather than
exposing scout.

**Default-deny per hostname.** Every hostname in `ingress.yml` ends in `http_status:404`, and so does
the file. A request reaches a backend only because a rule says so.

**Before adding a hostname, ask: what is its own authority, and does it survive being public?**
Four have no Access app. Two carry authorisation in every request — den-edge's device API authorises
itself, and a play ticket is good for one release for 24 hours. Den TV (`den-tv`, `access: public`) is a static-only
host face whose build calls the device API; putting an interactive login in front of it breaks TV startup. Den Web (`d`, `access:
public`), open so a shared link can be browsed without an account: the library it syncs is end-to-end
encrypted, its name refuses the TV-only routes, and den-edge relays scout to paired devices only. That
last one is the condition — a den-edge without the scout gate must not be public. An addon's JSON API has no
such property: bypassed, scout becomes a free public aggregator whose scraping leaves from the home
IP, so the indexers rate-limit and blocklist *you*. That is an availability bug, not a hosting cost.

**The service token lives only on the TVs.** It reaches them through den-edge's library log, so it
rotates without an app release. No server-side component holds a copy — which is why den-remux and
den-subtitles alias public names to LAN addresses rather than talking to each other through
Cloudflare. Two services on the same box should not need the WAN to reach each other.

**An allow policy is not a login.** Access ships with no identity provider, and one-time PIN is not
added automatically. Without one, the login page offers only "Login with Cloudflare" — a Cloudflare
*dashboard* account — so an allowed address that is an ordinary mailbox is told "That account does
not have access", and the app is unreachable by the exact person it allows. `apply.sh` now converges
the one-time PIN login method for this reason.

**Video never goes through the tunnel.** den-reel and den-remux are absent on purpose: Cloudflare's
terms restrict serving video through the CDN/Tunnel outside Stream/R2, and it would spend home upload
bandwidth. `cast.<domain>` is public here, but it is a tiny static sender/away-player only. Its signed
media URL uses the home's public IP directly, through den's on-demand nft/Caddy gate; there is no
`d-remux` hostname and no tunnel ingress to port 8095. Do not "fix" this.

## Free-plan limits, learned by hitting them

- Rate limiting: `period` and `mitigation_timeout` must both be **10**, and there is **one rule per
  zone**. The API rejects anything else with `not entitled`.
- Universal SSL: apex and one subdomain level, as above.
- Rule expressions: the docs' Free table lists only Path and Verified Bot as fields, but `http.host` is
  accepted, `in {…}` included — the `/pair` rule has matched on it since 2026-09-11, and on both names
  since 2026-09-14.
- Browser Integrity Check refuses Python's default User-Agent with its own 403 (`error code: 1010`) before
  the tunnel, so any probe here names itself and trusts only answers carrying den-edge's `x-request-id`.
- IPv6: Cloudflare documents counting IPv6 per /64 only for its *legacy* rate limiting; the current
  rules' docs are silent. den-edge buckets IPv6 by /64 itself (0.81.0), so don't lean on the edge alone.

## Zone settings (https, HSTS)

`access.json` carries a `zone_settings` block because these are zone-wide, not per-hostname, and so
had lived only in the dashboard. Until 2026-09-19 `http://d` answered **200 with the web app**, not a
redirect: anyone typing the name got the library UI in cleartext, where anything on the path can
rewrite the JavaScript that holds the library keys. `always_use_https` closes the door and HSTS stops
it being tried again after one visit.

`apply.sh` converges these, as it does a rate limit, rather than only reporting them — the blast
radius is a redirect. **`preload` stays false.** Browsers honour a preload entry long after the header
stops being sent, it binds every name in the zone, and it needs `max_age` ≥ 31536000 to qualify at
all. Raise `max_age` only once you are sure nothing in the zone can ever need plain http.

## Token scopes

`apply.sh` needs an API token with:

```
Account | Cloudflare Tunnel         : Edit
Account | Access: Apps and Policies : Edit
Account | Access: Service Tokens    : Edit     <- separate permission; easy to miss
Account | Access: Organizations, Identity Providers, and Groups : Edit
Zone    | DNS                       : Edit
Zone    | Zone                      : Read
Zone    | Zone WAF                  : Edit
Zone    | Cache Rules               : Edit     <- exact-path service-worker bypass
Zone    | Zone Settings             : Edit     <- always_use_https and HSTS
```

Scope it to the one account and the one zone — not the public-media zone, which has its own token on
the box for the listener's DNS self-healing. Keeping them separate means neither can touch the other's
records.

The token is kept, not created per change: it lives in the `homelab-env` Bitwarden note and in
`~/.cf-token` (0600, outside the repo so it cannot be committed). Give it a real expiry, a few months
out, so a forgotten token cannot outlive its usefulness in silence.

Two things that cost time once each, worth knowing before they cost it again:

- **`"status": "active"` from `/user/tokens/verify` only means "not revoked".** A token can verify as
  active and still be unusable, because a TTL can put `not_before` in the future. The dry run below is
  the real test.
- **Every permission above is load-bearing, and a missing one does not always announce itself.**
  Dropping `Cache Rules` makes `apply.sh` exit before it reaches DNS — by design, since it refuses to
  infer "no cache rules exist" from a read it was not allowed to make. Editing a token in the
  dashboard re-submits the whole permission form, so check the list afterwards: this has already
  happened once, to this token, while only its TTL was being changed.
