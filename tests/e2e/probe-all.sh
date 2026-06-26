#!/usr/bin/env bash
# probe-all.sh — run every e2e probe against a deployed VPS.
#
# Usage:
#   ./tests/e2e/probe-all.sh <host>
#
# Where <host> is the public hostname or IP of the deployed VPS. Each
# probe prints PASS/FAIL line-by-line; this script aggregates the exit
# codes and reports the count at the end.

set -uo pipefail

if [[ $# -lt 1 ]]; then
	echo "Usage: $0 <host>" >&2
	exit 2
fi

HOST=$1
DIR="$(cd "$(dirname "$0")" && pwd)"

if [[ -t 1 ]]; then
	GREEN='\033[0;32m'
	RED='\033[0;31m'
	BOLD='\033[1m'
	RESET='\033[0m'
else
	GREEN=''
	RED=''
	BOLD=''
	RESET=''
fi

probes=(
	probe-dns.sh
	probe-source-ip.sh
	probe-tls.sh
	probe-admin.sh
	probe-carrier-set.sh
	probe-services.sh
)

failures=0
for probe in "${probes[@]}"; do
	printf '%b\n' "${BOLD}== $probe ==${RESET}"
	if "$DIR/$probe" "$HOST"; then
		:
	else
		failures=$((failures + 1))
	fi
	echo
done

if (( failures == 0 )); then
	printf '%b\n' "${GREEN}All probes passed.${RESET}"
	exit 0
else
	printf '%b\n' "${RED}${failures} probe(s) failed.${RESET}"
	exit "$failures"
fi
