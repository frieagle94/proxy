# DNS-filter VPS

DNS-based content filter for 4× Huawei B535-232a routers across 3 sites,
hosted on a single Hetzner CAX11 VPS (~€3.30/mo).

Blocks porn, gambling, fraud/phishing, and malware via AdGuard Home plus
curated blocklists. Sites point their LAN DNS at this VPS via plain port 53;
nftables locks the resolver down to Italian mobile-carrier IP ranges so it
isn't a worldwide open resolver. Caddy fronts the AdGuard admin UI with
Let's Encrypt TLS.

Full design rationale, trade-offs, and known limitations live in the plan:
`~/.claude/plans/stateless-gliding-hare.md`.

## Repository layout

| Path | What it is |
|---|---|
| `deploy.sh` | Bootstrap script — installs everything on a fresh Debian 12 VPS. Idempotent. |
| `docker-compose.yml` | AdGuard Home (host network) + Caddy (bridge, TLS termination). |
| `Caddyfile` | TLS reverse-proxy in front of AdGuard's admin UI, with security headers. |
| `nftables.conf` | Firewall — default-drop input; accepts DNS only from Italian carrier ranges. |
| `scripts/refresh-carrier-asns.sh` | Pulls current carrier prefixes from BGP, atomically updates the nftables set. |
| `scripts/refresh-carrier-asns.service` | Systemd one-shot unit running the above. |
| `scripts/refresh-carrier-asns.timer` | Weekly schedule with randomised window. |
| `.env.example` | Template — copy to `.env`, set `DOMAIN` and `ACME_EMAIL` before deploying. |
| `tests/` | Four-tier test suite (static, unit, integration, e2e). See `tests/README.md`. |
| `Makefile` | Shortcuts for every common task. Run `make` to list. |

Each file has heavy inline comments explaining design choices and gotchas.
Start there if something looks surprising.

## Quick reference

```sh
make               # show every available target
make deploy        # bootstrap a fresh VPS (run as root, on the VPS)
make up            # bring the stack up
make logs SERVICE=adguard
make refresh-asns  # re-pull carrier prefix list now
make backup        # snapshot adguard/ to ./backups/
make test          # static + unit + integration
make test-e2e HOST=adguard.example.com
```

## Deploy

On the VPS (Debian 12, as root):

```sh
git clone <this-repo> /opt/proxy && cd /opt/proxy
cp .env.example .env
$EDITOR .env                  # set DOMAIN and ACME_EMAIL
make deploy                   # or: ./deploy.sh
```

Then:

1. Point a DNS A record for `$DOMAIN` to the VPS's public IP.
2. Open `https://$DOMAIN` and run AdGuard Home's setup wizard:
   - Admin web interface: `0.0.0.0:3000` (must stay 3000 to match the Caddyfile).
   - DNS listener: `0.0.0.0:53`.
   - Pick a strong username/password.
   - Upstream DNS: `tls://dns.quad9.net`.
   - Bootstrap DNS: `9.9.9.9, 149.112.112.112`.
   - Enable DNSSEC validation, force safe search, force safe browsing,
     force YouTube restricted mode.
3. Filters → DNS blocklists: enable AdGuard DNS filter, OISD Big,
   HaGeZi Pro++, HaGeZi Gambling, HaGeZi Threat Intelligence, an NSFW list.
4. On each B535-232a: set primary and secondary LAN DNS to the VPS IP;
   disable IPv6 on the mobile network; reboot the router.

## Operations

### Manually refresh carrier prefixes

```sh
sudo systemctl start refresh-carrier-asns.service
journalctl -u refresh-carrier-asns.service -n 50
```

### Inspect the live carrier_v4 set

```sh
sudo nft list set inet filter carrier_v4 | head
sudo nft list set inet filter carrier_v4 | grep -cE '[0-9]+\.'
```

### Reload firewall after editing nftables.conf

```sh
sudo systemctl reload nftables
```

### Watch DNS queries arriving

```sh
docker logs -f adguard
```

Or, in the admin UI: Query Log.

### Update AdGuard Home

```sh
cd /opt/proxy
$EDITOR docker-compose.yml      # bump the v0.107 tag after reading release notes
docker compose pull
docker compose up -d
```

### Add or remove a carrier

Edit the `ASNS=( ... )` array in `scripts/refresh-carrier-asns.sh`, then:

```sh
sudo install -m 0755 scripts/refresh-carrier-asns.sh \
    /usr/local/sbin/refresh-carrier-asns.sh
sudo systemctl start refresh-carrier-asns.service
```

### Backup AdGuard config

```sh
tar czf adguard-backup-$(date +%F).tar.gz adguard/conf/
```

Copy the tarball off-box. The directory contains the bcrypted admin
password and your blocklist selections — restoring it brings the resolver
back to its current state on a new VPS.

## Troubleshooting

**DNS queries from a site time out.**
Check whether the site's public IP is in the carrier set:

```sh
sudo nft get element inet filter carrier_v4 { <site-public-ip> }
```

Find the site's public IP from a LAN device via `curl ifconfig.me`. If the
lookup says "no such element", identify the carrier (a quick whois/ASN
lookup on the site IP works) and add its ASN to the refresh script.

**Caddy can't get a certificate.**
- Verify the A record: `dig +short $DOMAIN`.
- Verify port 80 is reachable: `curl -I http://$DOMAIN/.well-known/`.
- Check Caddy logs: `docker logs caddy`.

**Locked out of SSH after deploy.**
The deploy hardens SSH only when `/root/.ssh/authorized_keys` was
non-empty at the time. If hardening did run and your key is suddenly
rejected:

- Hetzner Cloud Console → "Console" (web KVM) → log in with the rescue
  root password → edit `/etc/ssh/sshd_config` and `systemctl reload ssh`.

**Browser still reaches a blocked site.**
Almost certainly a DoH bypass — Chrome/Firefox/iOS encrypted DNS routes
around your router DNS silently. Confirmed by visiting the same domain
from `nslookup`/`dig` (which goes through router DNS) and seeing it blocked
there. Fix requires either egress-filtering at the site (needs hardware
behind the B535) or device-level browser policies.

## Testing

```sh
./tests/run.sh                           # static + unit + integration
./tests/run.sh static                    # fast lint/syntax pass
./tests/run.sh e2e adguard.example.com   # probes against a deployed VPS
```

See `tests/README.md` for the full breakdown of what each tier covers.

## Cost / scale

- VPS: Hetzner CAX11 (ARM Ampere, 2 vCPU / 4 GB RAM / 40 GB disk) — €3.29/mo.
- DNS: 4 sites × ~10 active devices × ~5 QPS sustained ≈ 200 QPS peak.
  CAX11 handles 1000+ QPS easily.
- Bandwidth: <1 GB/month for DNS traffic. Hetzner's 20 TB/month allowance
  is irrelevant for this workload.
