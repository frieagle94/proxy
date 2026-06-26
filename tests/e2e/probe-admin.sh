#!/usr/bin/env bash
# probe-admin.sh — verify the AdGuard admin UI is reachable via Caddy and
# that the security headers from the Caddyfile are present.
#
# Usage:
#   ./tests/e2e/probe-admin.sh <host>

set -uo pipefail

HOST=${1:?usage: $0 <host>}
fail=0

pass() { echo "PASS: $*"; }
flunk() { echo "FAIL: $*"; fail=$((fail + 1)); }

body_file=$(mktemp)
headers_file=$(mktemp)
trap 'rm -f "$body_file" "$headers_file"' EXIT

# Fetch headers and body separately. -sS = quiet but show errors.
# We don't follow redirects: AdGuard's wizard returns 200 directly,
# the login page after setup is 302 → /login.html which is still
# served by Caddy on the same domain.
http_code=$(curl -sS -o "$body_file" -D "$headers_file" \
	-w '%{http_code}' "https://$HOST/" 2>/dev/null || echo 000)

# ---------------------------------------------------------------------------
# Response body contains AdGuard's HTML
# ---------------------------------------------------------------------------
if grep -q "AdGuard" "$body_file" 2>/dev/null; then
	pass "Admin UI returns AdGuard's HTML (HTTP $http_code)"
else
	flunk "Admin UI did not return AdGuard's HTML (HTTP $http_code)"
fi

# ---------------------------------------------------------------------------
# Security headers
# ---------------------------------------------------------------------------
check_header() {
	local header=$1 expected=$2
	if grep -iE "^${header}:" "$headers_file" | grep -qF "$expected"; then
		pass "$header contains '$expected'"
	else
		flunk "$header missing or does not contain '$expected'"
	fi
}

check_header "Strict-Transport-Security" "max-age=63072000"
check_header "X-Content-Type-Options"     "nosniff"
check_header "Referrer-Policy"            "no-referrer"
check_header "X-Frame-Options"            "DENY"

exit "$fail"
