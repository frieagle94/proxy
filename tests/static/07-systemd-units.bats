#!/usr/bin/env bats
# Static tier: `systemd-analyze verify` against the service and timer.
#
# `systemd-analyze verify` parses a unit file and validates:
#   * Syntax: directive names, required sections.
#   * Semantic consistency: unit dependencies resolvable, options
#     compatible with each other.
#   * ExecStart paths exist on the local filesystem.
#
# The last point matters: we copy the refresh script to a temp location
# that matches its production install path (/usr/local/sbin/) before
# running verify, so the ExecStart= reference resolves. Without this
# step the test would always warn.

load "$BATS_TEST_DIRNAME/../lib/helpers.bash"

setup() {
	# Stage the script at its production path so the unit's ExecStart=
	# reference resolves during verify. We do this in-container; it
	# doesn't touch the host.
	install -m 0755 \
		"$(project_file scripts/refresh-carrier-asns.sh)" \
		/usr/local/sbin/refresh-carrier-asns.sh
}

teardown() {
	rm -f /usr/local/sbin/refresh-carrier-asns.sh
}

@test "systemd-analyze verify: refresh-carrier-asns.service" {
	run systemd-analyze verify --no-pager \
		"$(project_file scripts/refresh-carrier-asns.service)"
	assert_success
}

@test "systemd-analyze verify: refresh-carrier-asns.timer" {
	# The timer references its sibling service; verify follows the link
	# so the service file must also be resolvable. We copy both to a
	# scratch dir and verify from there.
	tmpdir=$(mktemp -d)
	install -m 0644 \
		"$(project_file scripts/refresh-carrier-asns.service)" \
		"$tmpdir/refresh-carrier-asns.service"
	install -m 0644 \
		"$(project_file scripts/refresh-carrier-asns.timer)" \
		"$tmpdir/refresh-carrier-asns.timer"
	run systemd-analyze verify --no-pager "$tmpdir/refresh-carrier-asns.timer"
	rm -rf "$tmpdir"
	assert_success
}

@test "service unit: declares TimeoutSec" {
	# Regression guard for review-finding #11 — we added TimeoutSec to
	# prevent a hung bgpq4 from blocking the unit forever.
	run grep -E '^TimeoutSec=' "$(project_file scripts/refresh-carrier-asns.service)"
	assert_success
}

@test "timer unit: declares Persistent=true" {
	# Without Persistent, a VPS that's down across the scheduled time
	# would skip the refresh until the next week.
	run grep -E '^Persistent=true' "$(project_file scripts/refresh-carrier-asns.timer)"
	assert_success
}

@test "timer unit: declares RandomizedDelaySec" {
	# Avoids hammering RIPE WHOIS in lock-step with every other systemd
	# install on the planet.
	run grep -E '^RandomizedDelaySec=' "$(project_file scripts/refresh-carrier-asns.timer)"
	assert_success
}
