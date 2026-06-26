#!/usr/bin/env bash
# deploy.sh — provision a fresh Debian 12 VPS to run the DNS-filter stack.
#
# What it does, in order
# ----------------------
#   1. Preflight: must run as root, .env must be present.
#   2. Install base packages from Debian (nftables, bgpq4, fail2ban, …).
#   3. Add Docker's official apt repo and install Docker CE + Compose v2
#      (Debian's `docker.io` ships Docker 20.10 without `docker compose`).
#   4. Harden SSH (no root login, no password auth) — but only when the
#      invoking root account has authorized_keys, to avoid lockout.
#   5. Enable unattended security updates.
#   6. Install the nftables ruleset and atomically reload it.
#   7. Install the carrier ASN refresh script + weekly systemd timer.
#   8. Run the refresh once synchronously so the firewall has a populated
#      carrier_v4 set before AdGuard starts accepting queries.
#   9. Bring up the Docker stack.
#  10. Print the next manual steps for the operator.
#
# Idempotent: safe to re-run after edits. `apt install`, `install -m`,
# `systemctl enable`, and `docker compose up -d` are all no-op or
# non-destructive on second runs.
#
# Usage on the VPS (as root):
#     git clone <this-repo> /opt/proxy && cd /opt/proxy
#     cp .env.example .env && $EDITOR .env
#     ./deploy.sh

set -euo pipefail

# ---------------------------------------------------------------------------
# 1. Preflight
# ---------------------------------------------------------------------------

if [[ $EUID -ne 0 ]]; then
	echo "Must run as root." >&2
	exit 1
fi

REPO_DIR="$(cd "$(dirname "$0")" && pwd)"

if [[ ! -f "$REPO_DIR/.env" ]]; then
	echo "ERROR: $REPO_DIR/.env is missing." >&2
	echo "       Copy .env.example to .env and set DOMAIN + ACME_EMAIL." >&2
	exit 1
fi

export DEBIAN_FRONTEND=noninteractive

# ---------------------------------------------------------------------------
# 2. Base packages from Debian
# ---------------------------------------------------------------------------
# Deliberately NOT running `apt-get upgrade`. A full upgrade can pull in a
# new kernel that requires a reboot — surprising in a deploy script.
# Security patches are handled by unattended-upgrades (step 5).

apt-get update
apt-get -y install \
	nftables \
	bgpq4 \
	fail2ban \
	unattended-upgrades \
	ca-certificates \
	curl \
	gnupg

# ---------------------------------------------------------------------------
# 3. Docker CE from Docker's official apt repo
# ---------------------------------------------------------------------------
# Debian 12 main only ships `docker.io` (Docker 20.10) which does NOT
# include Docker Compose v2. This stack uses `docker compose` (v2 syntax),
# so we install Docker CE from Docker's own apt repo where the
# `docker-compose-plugin` package is published.
#
# The `command -v docker` guard makes the repo setup idempotent — on
# re-runs we just refresh package metadata.

if ! command -v docker >/dev/null 2>&1; then
	install -m 0755 -d /etc/apt/keyrings
	curl -fsSL https://download.docker.com/linux/debian/gpg \
		| gpg --dearmor -o /etc/apt/keyrings/docker.gpg
	chmod a+r /etc/apt/keyrings/docker.gpg

	# /etc/os-release exposes $VERSION_CODENAME (bookworm on Debian 12).
	# shellcheck disable=SC1091
	. /etc/os-release
	echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/debian $VERSION_CODENAME stable" \
		> /etc/apt/sources.list.d/docker.list

	apt-get update
fi

apt-get -y install \
	docker-ce \
	docker-ce-cli \
	containerd.io \
	docker-buildx-plugin \
	docker-compose-plugin

# ---------------------------------------------------------------------------
# 4. SSH hardening
# ---------------------------------------------------------------------------
# We only harden SSH when the invoking root account already has at least
# one public key authorised. Otherwise disabling password auth would lock
# us out — bad in a deploy script.

SSHD_CONFIG=/etc/ssh/sshd_config
if [[ -s /root/.ssh/authorized_keys ]]; then
	# Use sed -E with explicit anchors. The `[# ]*` prefix matches both
	# the commented default (`#PermitRootLogin yes`) and an
	# already-uncommented line — making this idempotent across re-runs.
	sed -i -E \
		-e 's/^[# ]*PermitRootLogin.*/PermitRootLogin prohibit-password/' \
		-e 's/^[# ]*PasswordAuthentication.*/PasswordAuthentication no/' \
		-e 's/^[# ]*KbdInteractiveAuthentication.*/KbdInteractiveAuthentication no/' \
		"$SSHD_CONFIG"
	# `reload` rather than `restart` keeps the current SSH session alive.
	systemctl reload ssh
	echo "SSH hardened: password auth disabled, root login key-only."
else
	echo "WARNING: /root/.ssh/authorized_keys missing or empty."
	echo "         Skipping SSH hardening to avoid lockout."
	echo "         Add your public key to authorized_keys and re-run deploy.sh."
fi

# fail2ban ships with the sshd jail enabled by default on Debian, so no
# additional config is needed for basic SSH brute-force protection.
systemctl enable --now fail2ban

# ---------------------------------------------------------------------------
# 5. Unattended security updates
# ---------------------------------------------------------------------------

dpkg-reconfigure -f noninteractive unattended-upgrades

# ---------------------------------------------------------------------------
# 6. nftables ruleset
# ---------------------------------------------------------------------------
# `systemctl enable --now nftables` is a no-op when the service is already
# running, which means a freshly-installed /etc/nftables.conf would NOT be
# applied on re-runs of this script. An explicit `reload-or-restart`
# guarantees the new ruleset is loaded (reload uses `nft -f /etc/nftables.conf`).

install -m 0644 "$REPO_DIR/nftables.conf" /etc/nftables.conf
systemctl enable nftables
systemctl reload-or-restart nftables

# ---------------------------------------------------------------------------
# 7. Carrier ASN refresh script + systemd timer
# ---------------------------------------------------------------------------

install -m 0755 "$REPO_DIR/scripts/refresh-carrier-asns.sh" \
	/usr/local/sbin/refresh-carrier-asns.sh
install -m 0644 "$REPO_DIR/scripts/refresh-carrier-asns.service" \
	/etc/systemd/system/refresh-carrier-asns.service
install -m 0644 "$REPO_DIR/scripts/refresh-carrier-asns.timer" \
	/etc/systemd/system/refresh-carrier-asns.timer
systemctl daemon-reload
systemctl enable --now refresh-carrier-asns.timer

# ---------------------------------------------------------------------------
# 8. Populate carrier_v4 NOW (synchronous)
# ---------------------------------------------------------------------------
# The nftables ruleset boots with an empty carrier_v4 set (fail-closed).
# Populate it before Docker starts AdGuard, otherwise the first DNS query
# from a site would be rejected and we'd have no signal that the service
# is otherwise healthy. Type=oneshot makes this synchronous; set -e bails
# if the refresh fails.

systemctl start refresh-carrier-asns.service

# ---------------------------------------------------------------------------
# 9. Docker stack
# ---------------------------------------------------------------------------

cd "$REPO_DIR"
docker compose pull
docker compose up -d

# ---------------------------------------------------------------------------
# 10. Operator handoff
# ---------------------------------------------------------------------------

PUBLIC_IP=$(curl -fsS --max-time 5 https://ifconfig.me || echo "<your-vps-ip>")

cat <<EOF

Bootstrap complete.

Next manual steps:
  1. Point a DNS A record for the domain in .env to: $PUBLIC_IP
  2. Wait ~30 s for Caddy to issue a TLS certificate, then open
       https://<your-domain>
     Complete the AdGuard Home setup wizard:
       - Admin web interface: 0.0.0.0:3000
       - DNS listener:        0.0.0.0:53
       - Pick a strong username/password
       - Upstream DNS:  tls://dns.quad9.net
       - Bootstrap DNS: 9.9.9.9, 149.112.112.112
       - Enable DNSSEC validation, force safe search, force safe browsing,
         force YouTube restricted mode
  3. Filters -> DNS blocklists: enable AdGuard DNS filter, OISD Big,
     HaGeZi Pro++, HaGeZi Gambling, HaGeZi Threat Intelligence, an NSFW list.
  4. On each Huawei B535-232a:
       Settings -> DHCP -> DHCP settings
         Primary DNS   = $PUBLIC_IP
         Secondary DNS = $PUBLIC_IP
       Settings -> Mobile network: IP type -> IPv4 only
       Reboot the router.

EOF
