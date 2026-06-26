#!/usr/bin/env bash
# refresh-carrier-asns.sh — refresh the inet/filter/carrier_v4 nftables set
# with current Italian carrier IPv4 prefixes pulled from public BGP data.
#
# Why this script exists
# ----------------------
# The VPS's AdGuard Home is intended to serve only Italian mobile/fixed-line
# ISP customers. Because the B535 routers are behind carrier-grade NAT, we
# can't whitelist specific site IPs — we have to whitelist the carrier's
# entire announced prefix space. bgpq4 queries RIPE WHOIS for each ASN's
# announced IPv4 prefixes; we union them and install them into the
# carrier_v4 nftables set.
#
# Safety properties
# -----------------
#   * Atomic: flush + add are wrapped in a single `nft -f -` transaction,
#     so DNS service never sees an empty set between the two operations.
#   * Per-ASN failure check: explicit per-iteration test (see big comment
#     below) — if any bgpq4 invocation errors, the script aborts before
#     mutating the set. Prevents silently shipping a partial set that
#     excludes one carrier's customers.
#   * Sanity floor (>= MIN_PREFIXES): final guard against a bgpq4 that
#     exits 0 but returns an empty list (e.g. WHOIS rate-limited).
#
# Activation
# ----------
#   * Weekly: refresh-carrier-asns.timer.
#   * On deploy: deploy.sh runs `systemctl start refresh-carrier-asns.service`
#     once synchronously to populate the set before Docker comes up.

set -euo pipefail

# Italian carrier/ISP ASNs whose customers may query the resolver.
#   AS3269   — TIM
#   AS30722  — Vodafone IT
#   AS1267   — WindTre (ex Wind)
#   AS12874  — Fastweb (WindTre group)
#   AS210278 — Iliad Italia
# Edit this list and re-run the script if you add/change carriers.
ASNS=(AS3269 AS30722 AS1267 AS12874 AS210278)

# Minimum total prefix count we expect across all ASNs combined. TIM alone
# typically announces 500+ prefixes; the floor of 100 is the "something is
# obviously broken" trip-wire.
MIN_PREFIXES=100

TMP=$(mktemp)
trap 'rm -f "$TMP" "$TMP.unsorted"' EXIT
: > "$TMP.unsorted"

# Per-iteration failure check
# ---------------------------
# `set -e` does NOT exit on a failed command inside a for-loop body — only
# the loop's overall exit code (= last iteration's exit code) propagates.
# `set -o pipefail` only catches the LHS-of-pipe exit, which here is again
# the for-loop's overall exit. Without an explicit per-iteration check, a
# bgpq4 failure on (say) AS30722 would be silently swallowed as long as the
# last ASN's lookup succeeds — yielding a partial set that drops a whole
# carrier's customers off the allowlist with no signal.
for asn in "${ASNS[@]}"; do
	if ! bgpq4 -4 -F '%n/%l\n' "$asn" >> "$TMP.unsorted"; then
		echo "ERROR: bgpq4 failed for $asn — aborting (set unchanged)." >&2
		exit 1
	fi
done

sort -u "$TMP.unsorted" > "$TMP"

count=$(wc -l < "$TMP")
if (( count < MIN_PREFIXES )); then
	echo "ERROR: only $count prefixes fetched (floor $MIN_PREFIXES) — aborting (set unchanged)." >&2
	exit 1
fi

# Single-transaction reload. The flush + add happen atomically; the
# carrier_v4 set is never observed empty by an in-flight DNS query.
elements=$(paste -sd, "$TMP")
nft -f - <<EOF
flush set inet filter carrier_v4
add element inet filter carrier_v4 { $elements }
EOF

echo "Loaded $count prefixes into inet/filter/carrier_v4"
