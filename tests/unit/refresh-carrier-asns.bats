#!/usr/bin/env bats
# Unit tests for scripts/refresh-carrier-asns.sh.
#
# The script is invoked exactly as it would be in production. We control
# its environment with two knobs:
#   * PATH prefixed by tests/unit/mocks/ so `bgpq4` and `nft` are our
#     stand-ins (see those files for the behaviour switches).
#   * MOCK_BGPQ4_MODE and MOCK_NFT_FAIL to drive the failure paths.
#
# Every test re-creates the capture file so assertions can't see
# leftovers from a prior run.

load "$BATS_TEST_DIRNAME/../lib/helpers.bash"

SCRIPT=
CAPTURE=

setup() {
	SCRIPT="$(project_file scripts/refresh-carrier-asns.sh)"
	CAPTURE=$(mktemp)
	rm -f "$CAPTURE"   # ensure absence — its presence is the signal that nft ran
	export NFT_CAPTURE_FILE=$CAPTURE
	export PATH="$BATS_TEST_DIRNAME/mocks:$PATH"
	unset MOCK_BGPQ4_MODE MOCK_NFT_FAIL
}

teardown() {
	rm -f "$CAPTURE"
}

assert_nft_called() {
	[[ -s "$CAPTURE" ]] || {
		echo "Expected nft to be called; capture file is empty/missing" >&2
		return 1
	}
}

assert_nft_NOT_called() {
	[[ ! -s "$CAPTURE" ]] || {
		echo "Expected nft NOT to be called; capture contains:" >&2
		cat "$CAPTURE" >&2
		return 1
	}
}

# ---------------------------------------------------------------------------
# Happy path
# ---------------------------------------------------------------------------

@test "success: exits 0, reports prefix count, calls nft once" {
	export MOCK_BGPQ4_MODE=success
	run "$SCRIPT"
	assert_success
	assert_output_contains "Loaded 150 prefixes"
	assert_nft_called
}

@test "success: nft transaction is flush+add in a single -f - invocation" {
	# Atomicity is load-bearing — between flush and add, the carrier_v4
	# set is empty and every live DNS query would be dropped. nftables
	# guarantees one `nft -f -` is one transaction, so the in-between
	# state is never observed. Verify the script does indeed bundle the
	# two operations.
	export MOCK_BGPQ4_MODE=success
	run "$SCRIPT"
	assert_success

	# Capture file: ARGS line tells us how nft was called, STDIN section
	# is the heredoc body.
	run grep -E '^ARGS: -f -' "$CAPTURE"
	assert_success
	run grep -E 'flush set inet filter carrier_v4' "$CAPTURE"
	assert_success
	run grep -E 'add element inet filter carrier_v4' "$CAPTURE"
	assert_success
}

@test "success: nft transaction order — flush precedes add" {
	export MOCK_BGPQ4_MODE=success
	run "$SCRIPT"
	assert_success

	# The two lines must appear in flush-before-add order.
	flush_line=$(grep -nE 'flush set inet filter carrier_v4' "$CAPTURE" | head -1 | cut -d: -f1)
	add_line=$(grep -nE 'add element inet filter carrier_v4' "$CAPTURE" | head -1 | cut -d: -f1)
	[[ -n "$flush_line" ]] && [[ -n "$add_line" ]] && [[ "$flush_line" -lt "$add_line" ]]
}

@test "success: dedups duplicates across carriers" {
	# AS3269 and AS30722 both announce 10.0.0.0/24 in the success_dup
	# mode. The `sort -u` in the script must collapse them to a single
	# entry in the resulting nft command.
	export MOCK_BGPQ4_MODE=success_dup
	run "$SCRIPT"
	assert_success

	count=$(grep -oE '10\.0\.0\.0/24' "$CAPTURE" | wc -l)
	[[ "$count" -eq 1 ]] || {
		echo "Expected 10.0.0.0/24 exactly once; got $count occurrences" >&2
		cat "$CAPTURE" >&2
		return 1
	}
}

# ---------------------------------------------------------------------------
# Failure: per-iteration bgpq4 failure
# ---------------------------------------------------------------------------

@test "fail_first: aborts non-zero, nft not invoked" {
	export MOCK_BGPQ4_MODE=fail_first
	run "$SCRIPT"
	assert_failure
	assert_output_contains "bgpq4 failed for AS3269"
	assert_nft_NOT_called
}

@test "fail_middle: aborts on AS1267, nft not invoked (the regression-guard case)" {
	# This is the case that motivated the explicit per-iteration check.
	# Without it, set -e+pipefail would miss this failure because the
	# last bgpq4 call (AS210278) succeeds.
	export MOCK_BGPQ4_MODE=fail_middle
	run "$SCRIPT"
	assert_failure
	assert_output_contains "bgpq4 failed for AS1267"
	assert_nft_NOT_called
}

@test "fail_last: aborts on AS210278, nft not invoked" {
	export MOCK_BGPQ4_MODE=fail_last
	run "$SCRIPT"
	assert_failure
	assert_output_contains "bgpq4 failed for AS210278"
	assert_nft_NOT_called
}

# ---------------------------------------------------------------------------
# Failure: prefix-count floor
# ---------------------------------------------------------------------------

@test "empty bgpq4 output: aborts with floor message, nft not invoked" {
	export MOCK_BGPQ4_MODE=empty
	run "$SCRIPT"
	assert_failure
	assert_output_contains "only 0 prefixes fetched"
	assert_nft_NOT_called
}

@test "under-floor output: aborts with floor message, nft not invoked" {
	export MOCK_BGPQ4_MODE=under_floor
	run "$SCRIPT"
	assert_failure
	assert_output_contains "prefixes fetched"
	assert_output_contains "aborting"
	assert_nft_NOT_called
}

# ---------------------------------------------------------------------------
# Failure: nft itself
# ---------------------------------------------------------------------------

@test "nft failure: script exits non-zero (set -e propagates)" {
	export MOCK_BGPQ4_MODE=success
	export MOCK_NFT_FAIL=1
	run "$SCRIPT"
	assert_failure
}

# ---------------------------------------------------------------------------
# Cleanup
# ---------------------------------------------------------------------------
#
# Both cleanup tests snapshot the set of /tmp/tmp.* files before and
# after running the script, and assert the set is unchanged. The capture
# file (NFT_CAPTURE_FILE, populated by the nft mock during the run) is
# excluded from the snapshot — it's our artefact, not the script's.

list_script_tmps() {
	# All /tmp/tmp.* files except the capture file.
	find /tmp -maxdepth 1 -name 'tmp.*' -not -path "$CAPTURE" 2>/dev/null | sort
}

@test "temp files cleaned up on success" {
	export MOCK_BGPQ4_MODE=success
	pre=$(list_script_tmps)
	run "$SCRIPT"
	assert_success
	post=$(list_script_tmps)
	[[ "$pre" == "$post" ]] || {
		echo "Leaked temp files on success:" >&2
		diff <(echo "$pre") <(echo "$post") >&2 || true
		return 1
	}
}

@test "temp files cleaned up on failure" {
	export MOCK_BGPQ4_MODE=fail_first
	pre=$(list_script_tmps)
	run "$SCRIPT"
	assert_failure
	post=$(list_script_tmps)
	[[ "$pre" == "$post" ]] || {
		echo "Leaked temp files on failure:" >&2
		diff <(echo "$pre") <(echo "$post") >&2 || true
		return 1
	}
}
