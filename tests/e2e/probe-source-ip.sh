#!/usr/bin/env bash
# probe-source-ip.sh — confirm the firewall drops queries from unauthorised
# source IPs.
#
# Usage:
#   ./tests/e2e/probe-source-ip.sh <host>
#
# MUST be run from a NON-carrier IP (office fibre, non-Italian VPN, etc.).
# A DNS query to the resolver should time out — that's the success
# signal. If the query returns ANY response, the firewall is broken.
#
# This is the inverse of probe-dns.sh and they must be run from
# different vantage points.

set -uo pipefail

HOST=${1:?usage: $0 <host>}
fail=0

pass() { echo "PASS: $*"; }
flunk() { echo "FAIL: $*"; fail=$((fail + 1)); }

# Send a DNS query with a short timeout and expect it to fail (no answer,
# no NXDOMAIN — actual silence due to the kernel dropping the packet).
# `dig +time=3 +tries=1` waits 3 s once. Connection-refused (TCP) or
# timeout (UDP) both count as "dropped".

out=$(dig +time=3 +tries=1 @"$HOST" example.com A 2>&1 || true)

if [[ "$out" == *"no servers could be reached"* ]] \
	|| [[ "$out" == *"timed out"* ]] \
	|| [[ "$out" == *"connection refused"* ]]; then
	pass "DNS from this source is dropped/refused (firewall is doing its job)"
else
	# Any actual response — answer, NXDOMAIN, SERVFAIL — means the
	# firewall let our packet through. That's a security failure if
	# we're not on a carrier IP.
	flunk "DNS query unexpectedly returned a response. Output was:"
	echo "$out"
	flunk "Are you on an Italian mobile carrier IP? If so, this probe is invalid here — switch to a non-carrier connection."
fi

exit "$fail"
