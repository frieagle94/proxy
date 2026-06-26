# Tests

End-to-end test suite for the DNS-filter VPS project. Four tiers:

| Tier | What it does | Speed | Where it runs |
|---|---|---|---|
| `static` | Lint/syntax-check every file (shellcheck, yamllint, `nft -c -f`, `caddy validate`, `systemd-analyze verify`, `docker compose config`). | Seconds | Containerised |
| `unit` | Bats tests for `scripts/refresh-carrier-asns.sh` against mocked `bgpq4`/`nft`. Covers success path, every failure mode, atomic-transaction guarantees. | Seconds | Containerised |
| `integration` | Brings up an isolated copy of the AdGuard + Caddy stack via Docker Compose and probes it (reachability, proxying, container restarts). | ~30 s | Host Docker daemon |
| `e2e` | Probes a *deployed* VPS over the public internet: DNS resolution, blocklist behaviour, TLS cert, source-IP firewall, carrier set health, refresh timer. | Seconds | Your laptop, targets a real host |

## Running

From the project root.

```sh
./tests/run.sh                 # static + unit + integration (default)
./tests/run.sh static          # static only
./tests/run.sh unit            # unit only
./tests/run.sh integration     # integration only
./tests/run.sh e2e adguard.example.com   # E2E probes against a live VPS
./tests/run.sh all             # everything except e2e
```

The runner builds a single Debian 12 test image (`tests/Dockerfile`) on
first invocation. Subsequent runs are fast — Docker caches the layers.

Prerequisites on your machine:

- Docker (with the Compose v2 plugin)
- `dig` (for the e2e probes — `brew install bind` on macOS,
  `apt install dnsutils` on Linux)
- `curl`

## What each tier verifies

### `tests/static/`

- **01-shellcheck.bats** — `shellcheck` against every shell script.
- **02-shell-syntax.bats** — `bash -n` quick parse.
- **03-yaml-lint.bats** — `yamllint` against compose files (config in `tests/.yamllint`).
- **04-compose-config.bats** — `docker compose config` validates the
  primary compose file and the test overlay; rejects missing env vars.
- **05-caddyfile.bats** — `caddy validate` against the production and
  test Caddyfiles.
- **06-nftables-syntax.bats** — `nft -c -f` parses `nftables.conf`
  without applying.
- **07-systemd-units.bats** — `systemd-analyze verify` against the
  service and timer units.
- **08-env-example.bats** — `.env.example` exposes exactly `DOMAIN`
  and `ACME_EMAIL`, both with placeholder values.
- **09-file-modes.bats** — `deploy.sh` and the refresh script are
  executable; config files are not.

### `tests/unit/`

`refresh-carrier-asns.bats` runs the live `scripts/refresh-carrier-asns.sh`
with `PATH` prefixed by `tests/unit/mocks/`. The mocked `bgpq4` and `nft`
let us drive every code path:

- normal success → set populated, atomic flush+add transaction.
- bgpq4 fails on first / middle / last ASN → script exits non-zero, `nft`
  never invoked.
- bgpq4 returns empty / under-floor count → script aborts, `nft` never
  invoked.
- Duplicate prefixes across ASNs → deduplicated in the resulting set.
- Temp files cleaned up on both success and failure paths.

### `tests/integration/`

A reduced docker-compose stack (`tests/integration/compose.test.yml`)
spins up:

- AdGuard Home on a bridge network with the DNS listener on host port 15353
  and admin UI on host port 13000.
- Caddy on host ports 18080/18443 with self-signed TLS (`tls internal`).
  Ports are in the high range to dodge common collisions (mDNSResponder
  on 5353, dev web servers on 8080).

Tests then probe:

- Stack comes up cleanly.
- AdGuard's admin UI responds on its admin port.
- Caddy proxies the admin UI (returns AdGuard's HTML).
- Both containers restart cleanly when killed.

Why a separate overlay: the production stack uses host networking so it
can bind privileged ports 53/853. Running that under a developer machine
would collide with `systemd-resolved` (Linux) or `mDNSResponder` (macOS).
The test overlay accepts the small fidelity loss to keep tests
self-contained. The production compose is still covered statically by
`04-compose-config.bats`.

### `tests/e2e/`

Shell scripts that run from your laptop and target a deployed VPS. Pass
the public hostname / IP as `$1`. They print PASS / FAIL line by line and
return non-zero on any failure.

- **probe-dns.sh** — Queries a known-blocked domain, expects 0.0.0.0 or
  NXDOMAIN; queries a known-clean domain, expects a real IP. Must be run
  from an authorised carrier IP (otherwise the firewall drops the
  packet and every probe times out — that's actually checked by
  `probe-source-ip.sh`).
- **probe-source-ip.sh** — Queries the resolver from an *unauthorised*
  source (your laptop's public IP, assumed not on an Italian carrier).
  Expects timeout. Confirms the firewall is doing its job.
- **probe-tls.sh** — Verifies the admin domain serves a valid Let's
  Encrypt certificate (CN matches, not self-signed, not expired).
- **probe-admin.sh** — HTTP GET on the admin URL returns AdGuard's login
  page and the security headers we configured in the Caddyfile.
- **probe-carrier-set.sh** — Over SSH: verifies `nft list set inet
  filter carrier_v4` returns >= 100 prefixes.
- **probe-services.sh** — Over SSH: verifies the refresh timer is
  active and the Docker stack is up.

The SSH-based probes need passwordless SSH to `root@<host>` (after the
deploy script's hardening). The DNS / TLS / HTTP probes don't.

## Adding tests

Each tier is a directory of `.bats` files (static, unit, integration) or
shell scripts (e2e). The runner globs `*.bats` / `probe-*.sh` and runs
everything alphabetically. Number-prefix bats files (`01-`, `02-`) to
control order if you depend on it.

Helpers shared across tests live in `tests/lib/helpers.bash`.
