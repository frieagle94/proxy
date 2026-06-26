#!/usr/bin/env bats
# Static tier: `docker compose config` validates yaml + env-var interpolation.
#
# Two-pronged:
#   1. With a valid .env, compose config must succeed.
#   2. With DOMAIN/ACME_EMAIL unset, compose config MUST FAIL — we use
#      `${VAR:?msg}` syntax precisely so a missing variable aborts the
#      stack rather than silently starting a broken Caddy.
#
# The test container ships docker-ce-cli + docker-compose-plugin (see
# tests/Dockerfile). It talks to the HOST docker daemon via the mounted
# /var/run/docker.sock — no docker-in-docker needed. Tests skip if the
# socket isn't reachable (e.g. some CI runners).

load "$BATS_TEST_DIRNAME/../lib/helpers.bash"

setup() {
	if [[ ! -S /var/run/docker.sock ]]; then
		skip "Docker socket not mounted into test container"
	fi
	cd "$PROJECT_ROOT"
}

@test "docker compose config: docker-compose.yml validates with DOMAIN+ACME_EMAIL set" {
	DOMAIN=example.com ACME_EMAIL=ops@example.com \
		run docker compose -f docker-compose.yml config --quiet
	assert_success
}

@test "docker compose config: docker-compose.yml FAILS when DOMAIN is missing" {
	# Unset DOMAIN explicitly to defeat any inherited value.
	unset DOMAIN
	ACME_EMAIL=ops@example.com \
		run docker compose -f docker-compose.yml config --quiet
	assert_failure
	assert_output_contains "DOMAIN must be set"
}

@test "docker compose config: docker-compose.yml FAILS when ACME_EMAIL is missing" {
	unset ACME_EMAIL
	DOMAIN=example.com \
		run docker compose -f docker-compose.yml config --quiet
	assert_failure
	assert_output_contains "ACME_EMAIL must be set"
}

@test "docker compose config: integration overlay validates standalone" {
	run docker compose -f tests/integration/compose.test.yml config --quiet
	assert_success
}
