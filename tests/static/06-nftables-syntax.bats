#!/usr/bin/env bats
# Static tier: `nft -c -f` parses nftables.conf without applying it.
#
# `-c` (--check) makes nft validate the file's syntax against the kernel's
# expression grammar but does NOT load any rules. Safe to run in a
# container without NET_ADMIN — and accurate, because nft's parser is the
# same code-path the kernel-loader uses.
#
# This catches: typos, missing semicolons, unknown set types, deprecated
# syntax. It does NOT catch logic errors (e.g. forgetting to allow SSH).
# Logic is the e2e tier's job.

load "$BATS_TEST_DIRNAME/../lib/helpers.bash"

@test "nft -c -f: nftables.conf parses" {
	run nft -c -f "$(project_file nftables.conf)"
	assert_success
}

@test "nftables.conf: contains carrier_v4 set declaration" {
	run grep -E 'set carrier_v4 \{' "$(project_file nftables.conf)"
	assert_success
}

@test "nftables.conf: input policy is drop" {
	# Fail-closed default policy is load-bearing for the resolver's
	# security posture. Regressing to 'accept' would silently expose
	# every port to the world.
	run grep -E 'policy drop' "$(project_file nftables.conf)"
	assert_success
}

@test "nftables.conf: DNS port 53 gated by carrier_v4" {
	# These two rules are the key piece — DNS open only to carrier IPs.
	run grep -E 'udp dport 53 ip saddr @carrier_v4 accept' "$(project_file nftables.conf)"
	assert_success
	run grep -E 'tcp dport 53 ip saddr @carrier_v4 accept' "$(project_file nftables.conf)"
	assert_success
}

@test "nftables.conf: SSH allowed unconditionally on port 22" {
	# Critical — losing SSH would brick the box. The rule must exist
	# without a source restriction.
	run grep -E '^\s*tcp dport 22 accept\s*$' "$(project_file nftables.conf)"
	assert_success
}
