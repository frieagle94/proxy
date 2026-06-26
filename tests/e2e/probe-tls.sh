#!/usr/bin/env bash
# probe-tls.sh — verify Caddy serves a valid Let's Encrypt cert.
#
# Usage:
#   ./tests/e2e/probe-tls.sh <host>
#
# Checks:
#   1. TLS handshake succeeds on port 443.
#   2. Issuer is Let's Encrypt (NOT Caddy's internal CA).
#   3. CN/SAN matches the hostname.
#   4. Cert not expired and won't expire within 14 days.

set -uo pipefail

HOST=${1:?usage: $0 <host>}
fail=0

pass() { echo "PASS: $*"; }
flunk() { echo "FAIL: $*"; fail=$((fail + 1)); }

# Fetch the cert. `s_client </dev/null` closes stdin immediately so
# openssl doesn't hang waiting for input. 2>&1 captures the cert chain.
cert_out=$(echo | openssl s_client -connect "$HOST:443" -servername "$HOST" 2>/dev/null \
	| openssl x509 -noout -text 2>/dev/null || true)

if [[ -z "$cert_out" ]]; then
	flunk "Could not retrieve a certificate from $HOST:443"
	exit 1
fi
pass "TLS handshake on $HOST:443 succeeded"

# ---------------------------------------------------------------------------
# Issuer
# ---------------------------------------------------------------------------
issuer=$(grep -E '^\s*Issuer:' <<<"$cert_out" | head -1)
if [[ "$issuer" == *"Let's Encrypt"* ]] || [[ "$issuer" == *"R10"* ]] || [[ "$issuer" == *"R11"* ]] || [[ "$issuer" == *"R3"* ]]; then
	pass "Issuer is Let's Encrypt: $issuer"
else
	flunk "Issuer is NOT Let's Encrypt: $issuer (Caddy may be serving its internal self-signed cert)"
fi

# ---------------------------------------------------------------------------
# Subject / SAN matches hostname
# ---------------------------------------------------------------------------
if grep -q "DNS:$HOST" <<<"$cert_out"; then
	pass "SAN includes DNS:$HOST"
else
	flunk "SAN does NOT include DNS:$HOST — cert is for a different name"
fi

# ---------------------------------------------------------------------------
# Expiry
# ---------------------------------------------------------------------------
# `openssl x509 -checkend N` exits 0 if cert is valid for at least N more
# seconds. 14 days = 1209600 s.
echo | openssl s_client -connect "$HOST:443" -servername "$HOST" 2>/dev/null \
	| openssl x509 -checkend 1209600 -noout >/dev/null
if [[ $? -eq 0 ]]; then
	pass "Cert valid for at least 14 more days"
else
	flunk "Cert expires within 14 days — renewal may be stuck"
fi

exit "$fail"
