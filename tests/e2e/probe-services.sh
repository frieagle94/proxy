#!/usr/bin/env bash
# probe-services.sh — SSH into the VPS and verify the Docker stack and
# systemd units are in the expected states.
#
# Usage:
#   ./tests/e2e/probe-services.sh <host>
#
# Requires passwordless `ssh root@<host>`.

set -uo pipefail

HOST=${1:?usage: $0 <host>}
fail=0

pass() { echo "PASS: $*"; }
flunk() { echo "FAIL: $*"; fail=$((fail + 1)); }

SSH=(ssh -o BatchMode=yes -o ConnectTimeout=5 "root@$HOST")

# ---------------------------------------------------------------------------
# systemd timer is active and enabled
# ---------------------------------------------------------------------------
timer_state=$("${SSH[@]}" "systemctl is-active refresh-carrier-asns.timer" 2>/dev/null || echo "unknown")
if [[ "$timer_state" == "active" ]]; then
	pass "refresh-carrier-asns.timer is active"
else
	flunk "refresh-carrier-asns.timer is '$timer_state' (expected 'active')"
fi

timer_enabled=$("${SSH[@]}" "systemctl is-enabled refresh-carrier-asns.timer" 2>/dev/null || echo "unknown")
if [[ "$timer_enabled" == "enabled" ]]; then
	pass "refresh-carrier-asns.timer is enabled (survives reboot)"
else
	flunk "refresh-carrier-asns.timer is '$timer_enabled' (expected 'enabled')"
fi

# ---------------------------------------------------------------------------
# nftables service is loaded and active
# ---------------------------------------------------------------------------
nft_state=$("${SSH[@]}" "systemctl is-active nftables" 2>/dev/null || echo "unknown")
if [[ "$nft_state" == "active" ]]; then
	pass "nftables service is active"
else
	flunk "nftables service is '$nft_state' (expected 'active')"
fi

# ---------------------------------------------------------------------------
# Docker stack — both containers running
# ---------------------------------------------------------------------------
adguard_state=$("${SSH[@]}" "docker inspect -f '{{.State.Status}}' adguard" 2>/dev/null || echo "absent")
if [[ "$adguard_state" == "running" ]]; then
	pass "adguard container: $adguard_state"
else
	flunk "adguard container: $adguard_state (expected 'running')"
fi

caddy_state=$("${SSH[@]}" "docker inspect -f '{{.State.Status}}' caddy" 2>/dev/null || echo "absent")
if [[ "$caddy_state" == "running" ]]; then
	pass "caddy container: $caddy_state"
else
	flunk "caddy container: $caddy_state (expected 'running')"
fi

# ---------------------------------------------------------------------------
# SSH hardening
# ---------------------------------------------------------------------------
# Verify password auth is disabled. The remote sshd_config should say
# PasswordAuthentication no.
pwd_auth=$("${SSH[@]}" "grep -E '^PasswordAuthentication' /etc/ssh/sshd_config" 2>/dev/null || echo "unset")
if [[ "$pwd_auth" == *"PasswordAuthentication no"* ]]; then
	pass "sshd PasswordAuthentication is no"
else
	flunk "sshd PasswordAuthentication: '$pwd_auth' (expected 'PasswordAuthentication no')"
fi

# ---------------------------------------------------------------------------
# fail2ban active
# ---------------------------------------------------------------------------
fail2ban_state=$("${SSH[@]}" "systemctl is-active fail2ban" 2>/dev/null || echo "unknown")
if [[ "$fail2ban_state" == "active" ]]; then
	pass "fail2ban service is active"
else
	flunk "fail2ban service is '$fail2ban_state' (expected 'active')"
fi

exit "$fail"
