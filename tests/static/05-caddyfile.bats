#!/usr/bin/env bats
# Static tier: `caddy validate` against the production and test Caddyfiles.
#
# Caddy is installed inside the test container (Debian package `caddy`).
# We run `caddy validate` directly — no nested docker, no host-path
# trickery needed.
#
# `caddy validate` substitutes `{$VAR}` references against the current
# environment before parsing the directives, so we set DOMAIN /
# ACME_EMAIL inline for the production check.

load "$BATS_TEST_DIRNAME/../lib/helpers.bash"

@test "caddy validate: production Caddyfile parses with env vars set" {
	DOMAIN=adguard.example.com ACME_EMAIL=ops@example.com \
		run caddy validate --adapter caddyfile --config "$(project_file Caddyfile)"
	assert_success
}

@test "caddy validate: test Caddyfile parses" {
	# The test Caddyfile doesn't reference env vars (it hardcodes :80 and
	# `tls internal`), so no environment is needed.
	run caddy validate --adapter caddyfile --config "$(project_file tests/integration/Caddyfile.test)"
	assert_success
}
