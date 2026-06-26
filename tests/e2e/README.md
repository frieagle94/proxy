# E2E probes

Shell scripts that target a *live* deployed VPS. They run from your
laptop and probe the public endpoints. Useful after a deploy, after a
change, and as periodic health checks.

## Layout

| Script | What it checks | Needs SSH? |
|---|---|---|
| `probe-all.sh` | Runs every other probe. Exits non-zero if any fail. | Mixed |
| `probe-dns.sh` | DNS queries: blocked domains return 0.0.0.0/NXDOMAIN; clean domains resolve. | No (must originate from a carrier IP) |
| `probe-source-ip.sh` | Verifies the firewall drops queries from non-carrier source IPs. | No (must originate OFF a carrier IP) |
| `probe-tls.sh` | Admin domain serves a valid Let's Encrypt cert (not self-signed, not expired). | No |
| `probe-admin.sh` | Admin UI returns AdGuard's HTML and the security headers. | No |
| `probe-carrier-set.sh` | The `carrier_v4` nftables set has >= 100 prefixes. | Yes |
| `probe-services.sh` | The refresh timer is enabled and the Docker stack is `up`. | Yes |

## Running

```sh
./tests/e2e/probe-all.sh <host>          # whole suite
./tests/e2e/probe-dns.sh <host>          # just one
./tests/e2e/probe-tls.sh adguard.example.com
```

`<host>` is the public hostname (or IP) of the deployed VPS — same value
as `$DOMAIN` in your `.env`. SSH-based probes assume passwordless
`root@<host>` access (after the deploy script's hardening).

## A note about source IP

`probe-dns.sh` and `probe-source-ip.sh` test *opposite* sides of the same
firewall rule. They must be run from different vantage points:

- `probe-dns.sh` should originate from one of the whitelisted Italian
  carriers (TIM / Vodafone / WindTre / Fastweb / Iliad). Tether your
  laptop to a phone on one of these carriers, then run the probe.
- `probe-source-ip.sh` should originate from anywhere else (office
  fibre, a non-Italian VPN, etc.) and verify the queries time out.

If you run both from the same connection you'll get one PASS and one
FAIL — which side passes tells you whether you're on a whitelisted
carrier.

## Exit codes

Each probe prints `PASS:` or `FAIL:` per check and exits 0 if every
check passed, 1 if any failed. `probe-all.sh` aggregates and exits with
the number of failed probes.
