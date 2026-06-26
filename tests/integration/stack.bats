#!/usr/bin/env bats
# Integration tests — bring up the actual AdGuard + Caddy stack via
# Docker Compose on the host daemon and probe it.
#
# These tests run on the HOST (not in the test container) because they
# need a real docker daemon to start the stack. bats must be installed:
#   * macOS:  brew install bats-core
#   * Linux:  apt install bats
#
# Each scenario brings the stack up in setup() and tears it down in
# teardown(), so test order doesn't matter and a failed test doesn't
# leave dangling containers.
#
# Listener ports (from tests/integration/compose.test.yml):
#   * AdGuard DNS:     127.0.0.1:15353/udp,tcp
#   * AdGuard admin:   127.0.0.1:13000/tcp
#   * Caddy plain:     127.0.0.1:18080/tcp
#   * Caddy TLS:       127.0.0.1:18443/tcp (self-signed)

load "$BATS_TEST_DIRNAME/../lib/helpers.bash"

COMPOSE_FILE="$BATS_TEST_DIRNAME/compose.test.yml"

# Bring stack up once per test (slow but isolated). If tests pile up this
# could be hoisted to setup_file()/teardown_file(), at the cost of order
# coupling between tests.
setup() {
	docker compose -f "$COMPOSE_FILE" up -d --quiet-pull >/dev/null

	# Wait for AdGuard to be healthy. Its install wizard responds with
	# HTTP 200 once the container is fully up. ~10 s on a cold image
	# pull; <1 s afterwards.
	local i
	for i in $(seq 1 30); do
		if curl -fsS -o /dev/null --max-time 2 http://127.0.0.1:13000/; then
			break
		fi
		sleep 1
	done

	# Wait for Caddy similarly.
	for i in $(seq 1 30); do
		if curl -fsS -o /dev/null --max-time 2 http://127.0.0.1:18080/; then
			break
		fi
		sleep 1
	done
}

teardown() {
	docker compose -f "$COMPOSE_FILE" down -v >/dev/null 2>&1 || true
}

# ---------------------------------------------------------------------------
# Reachability
# ---------------------------------------------------------------------------

@test "stack: AdGuard admin UI responds on 127.0.0.1:13000" {
	run curl -fsS -o /dev/null -w '%{http_code}' http://127.0.0.1:13000/
	assert_success
	# On a fresh container AdGuard responds 200 (install wizard).
	[[ "$output" == "200" || "$output" == "302" ]]
}

@test "stack: AdGuard DNS listener accepts TCP/15353" {
	# We don't probe the wire protocol — checking the TCP listener via
	# /dev/tcp confirms the bind. Wire-level DNS probes go in the e2e
	# tier where we have a fully-configured AdGuard.
	run bash -c "echo > /dev/tcp/127.0.0.1/15353 2>/dev/null && echo OK"
	[[ "$output" == "OK" ]]
}

# ---------------------------------------------------------------------------
# Caddy proxying
# ---------------------------------------------------------------------------

@test "Caddy: proxies HTTP requests through to AdGuard" {
	# Caddy listens on 18080 and reverse-proxies to adguard:3000.
	# AdGuard's root redirects to /install.html on a fresh container, so
	# we follow with -L to land on the wizard HTML which contains the
	# string "AdGuard".
	run curl -fsSL http://127.0.0.1:18080/
	assert_success
	[[ "$output" == *"AdGuard"* ]]
}

@test "Caddy: emits HSTS header on responses" {
	run curl -sI http://127.0.0.1:18080/
	assert_success
	assert_output_contains "Strict-Transport-Security"
}

@test "Caddy: emits X-Content-Type-Options header" {
	run curl -sI http://127.0.0.1:18080/
	assert_success
	assert_output_contains "X-Content-Type-Options"
	assert_output_contains "nosniff"
}

@test "Caddy: emits Referrer-Policy header" {
	run curl -sI http://127.0.0.1:18080/
	assert_success
	assert_output_contains "Referrer-Policy"
	assert_output_contains "no-referrer"
}

@test "Caddy: emits X-Frame-Options header" {
	run curl -sI http://127.0.0.1:18080/
	assert_success
	assert_output_contains "X-Frame-Options"
	assert_output_contains "DENY"
}

# ---------------------------------------------------------------------------
# Resilience
# ---------------------------------------------------------------------------

@test "restart: killing the AdGuard container recovers (restart policy)" {
	# The test stack uses restart: "no" so we manually restart and
	# verify the container can come back without state corruption.
	docker compose -f "$COMPOSE_FILE" kill adguard >/dev/null
	docker compose -f "$COMPOSE_FILE" start adguard >/dev/null

	local i
	for i in $(seq 1 30); do
		if curl -fsS -o /dev/null --max-time 2 http://127.0.0.1:13000/; then
			return 0
		fi
		sleep 1
	done
	echo "AdGuard did not come back online after restart" >&2
	return 1
}

@test "persistence: AdGuard work volume survives container recreation" {
	# Drop a marker file inside the work volume, recreate the container,
	# verify the marker is still there.
	docker exec proxy-test-adguard sh -c \
		'echo marker > /opt/adguardhome/work/.test-marker'

	docker compose -f "$COMPOSE_FILE" rm -fs adguard >/dev/null
	docker compose -f "$COMPOSE_FILE" up -d adguard >/dev/null

	# Wait for container to be back.
	local i
	for i in $(seq 1 30); do
		if docker exec proxy-test-adguard test -f /opt/adguardhome/work/.test-marker 2>/dev/null; then
			return 0
		fi
		sleep 1
	done
	echo "Marker file not found after container recreation" >&2
	return 1
}
