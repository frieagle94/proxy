#!/usr/bin/env bash
# probe-dns.sh — verify DNS resolution against the deployed VPS.
#
# Usage:
#   ./tests/e2e/probe-dns.sh <host>
#
# MUST be run from an authorised Italian carrier IP. If you're on a
# different connection, every probe will time out — see ../README.md.
#
# What we test:
#   1. A known-clean domain (example.com) resolves to a real IP.
#   2. AdGuard rewrites Google to forcesafesearch.google.com (proves
#      "force safe search" is active).
#   3. A category-blocked domain resolves to 0.0.0.0 or NXDOMAIN.
#   4. DNSSEC validation is on: a known-bad-DNSSEC domain returns SERVFAIL.

set -uo pipefail

HOST=${1:?usage: $0 <host>}
fail=0

pass() { echo "PASS: $*"; }
flunk() { echo "FAIL: $*"; fail=$((fail + 1)); }

# `dig +short +time=3 +tries=1` keeps probes snappy. We never want a probe
# to hang for 30 s.
DIG="dig +short +time=3 +tries=1 @$HOST"

# ---------------------------------------------------------------------------
# 1. Clean domain resolves
# ---------------------------------------------------------------------------
out=$($DIG example.com A 2>/dev/null || true)
if [[ "$out" =~ [0-9]+\.[0-9]+\.[0-9]+\.[0-9]+ ]]; then
	pass "example.com resolves to $out"
else
	flunk "example.com did not resolve (got: '$out')"
fi

# ---------------------------------------------------------------------------
# 2. Safe-search rewrite on Google
# ---------------------------------------------------------------------------
out=$($DIG www.google.com 2>/dev/null || true)
if [[ "$out" == *"forcesafesearch.google.com"* ]]; then
	pass "www.google.com rewritten to forcesafesearch.google.com"
else
	flunk "www.google.com NOT rewritten (got: '$out') — check 'Force safe search' in AdGuard"
fi

# ---------------------------------------------------------------------------
# 3. Category-blocked domain returns 0.0.0.0 or NXDOMAIN
# ---------------------------------------------------------------------------
# Pick a domain that virtually every adult/gambling blocklist covers.
# pornhub.com is the canonical adult-category test target.
BLOCKED=pornhub.com
out=$($DIG "$BLOCKED" A 2>/dev/null || true)
status_line=$(dig +time=3 +tries=1 @"$HOST" "$BLOCKED" 2>/dev/null | grep -E 'status:' || true)
if [[ -z "$out" ]] || [[ "$out" == "0.0.0.0" ]] || [[ "$status_line" == *"NXDOMAIN"* ]]; then
	pass "$BLOCKED is blocked (got: '${out:-NXDOMAIN}')"
else
	flunk "$BLOCKED is NOT blocked (got: '$out') — check blocklists"
fi

# ---------------------------------------------------------------------------
# 4. DNSSEC validation
# ---------------------------------------------------------------------------
# `dnssec-failed.org` is a community test domain with an intentionally
# broken DNSSEC signature. A resolver that validates DNSSEC will return
# SERVFAIL; one that doesn't, returns A records.
out=$(dig +time=3 +tries=1 @"$HOST" dnssec-failed.org A 2>/dev/null | grep -E 'status:' || true)
if [[ "$out" == *"SERVFAIL"* ]]; then
	pass "dnssec-failed.org returns SERVFAIL (DNSSEC validation active)"
else
	flunk "dnssec-failed.org did NOT return SERVFAIL — DNSSEC validation may be off"
fi

exit "$fail"
