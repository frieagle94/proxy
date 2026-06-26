#!/usr/bin/env bats
# Static tier: structural checks on .env.example.
#
# This file is the single source of truth for what env vars the stack
# expects. If someone adds a new variable to docker-compose.yml but
# forgets the .env.example entry, deploys will mysteriously fail. These
# tests close that loop.

load "$BATS_TEST_DIRNAME/../lib/helpers.bash"

@test ".env.example exists" {
	[[ -f "$(project_file .env.example)" ]]
}

@test ".env.example defines DOMAIN" {
	run grep -E '^DOMAIN=' "$(project_file .env.example)"
	assert_success
}

@test ".env.example defines ACME_EMAIL" {
	run grep -E '^ACME_EMAIL=' "$(project_file .env.example)"
	assert_success
}

@test ".env.example placeholders are obviously fake" {
	# We do NOT want a real domain or real email shipped in the example.
	# Both should contain 'example' so accidental copy-paste deploys
	# fail loudly rather than send Let's Encrypt mail to a stranger.
	run grep -E '^DOMAIN=.*example\.' "$(project_file .env.example)"
	assert_success
	run grep -E '^ACME_EMAIL=.*example\.' "$(project_file .env.example)"
	assert_success
}

@test ".env.example covers every variable used by docker-compose.yml" {
	# Extract ${VAR...} references from docker-compose.yml (excluding
	# YAML comments — we use `${VAR:?...}` in comments to document the
	# syntax, which is not an actual variable reference) and ensure each
	# one is present in .env.example. Regression guard against the
	# "added a var but forgot the example" foot-gun.
	mapfile -t referenced < <(
		sed 's/#.*//' "$(project_file docker-compose.yml)" \
			| grep -oE '\$\{[A-Z_][A-Z0-9_]*' \
			| sed 's/^\${//' | sort -u
	)
	for var in "${referenced[@]}"; do
		if ! grep -qE "^${var}=" "$(project_file .env.example)"; then
			echo "Variable $var referenced in docker-compose.yml but missing from .env.example" >&2
			return 1
		fi
	done
}

@test ".env.example loads cleanly under `set -a; source`" {
	# A malformed .env.example would crash the deploy. Verify it parses.
	(
		set -a
		# shellcheck disable=SC1091
		source "$(project_file .env.example)"
		set +a
		[[ -n "${DOMAIN:-}" ]] && [[ -n "${ACME_EMAIL:-}" ]]
	)
}
