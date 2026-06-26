#!/usr/bin/env bash
# probe-carrier-set.sh — SSH into the VPS and verify the carrier_v4
# nftables set is healthy.
#
# Usage:
#   ./tests/e2e/probe-carrier-set.sh <host>
#
# Requires passwordless `ssh root@<host>` (the deploy script hardens to
# key-only auth, so this works once your key is in
# /root/.ssh/authorized_keys).

set -uo pipefail

HOST=${1:?usage: $0 <host>}
fail=0

pass() { echo "PASS: $*"; }
flunk() { echo "FAIL: $*"; fail=$((fail + 1)); }

# ---------------------------------------------------------------------------
# Set exists and is populated
# ---------------------------------------------------------------------------
# Pipe to wc -l counts the lines of `elements = { ... }` output. Empty
# set → 0 lines of element content. Populated set → at least one line.
count=$(ssh -o BatchMode=yes -o ConnectTimeout=5 "root@$HOST" \
	"nft list set inet filter carrier_v4 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/[0-9]+' | wc -l" \
	2>/dev/null || echo 0)

if (( count >= 100 )); then
	pass "carrier_v4 has $count prefixes (>= 100 floor)"
elif (( count > 0 )); then
	flunk "carrier_v4 has only $count prefixes (under 100 floor) — refresh may have failed"
else
	flunk "carrier_v4 set is empty or unreachable — DNS will fail closed"
fi

# ---------------------------------------------------------------------------
# Refresh service status
# ---------------------------------------------------------------------------
last_exit=$(ssh -o BatchMode=yes -o ConnectTimeout=5 "root@$HOST" \
	"systemctl show refresh-carrier-asns.service -p ExecMainStatus --value" \
	2>/dev/null || echo "unknown")

if [[ "$last_exit" == "0" ]]; then
	pass "refresh-carrier-asns.service: last run exited 0"
else
	flunk "refresh-carrier-asns.service: last exit was '$last_exit' (expected 0)"
fi

exit "$fail"
