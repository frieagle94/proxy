#!/usr/bin/env bats
# Static tier: .gitignore covers the right things.
#
# Secrets and runtime state must not land in git. This is a thin tripwire
# against accidental commits.

load "$BATS_TEST_DIRNAME/../lib/helpers.bash"

@test ".gitignore exists" {
	[[ -f "$(project_file .gitignore)" ]]
}

@test ".gitignore excludes .env" {
	run grep -E '^\.env$' "$(project_file .gitignore)"
	assert_success
}

@test ".gitignore excludes AdGuard runtime state" {
	run grep -E '^adguard/work/?$' "$(project_file .gitignore)"
	assert_success
	run grep -E '^adguard/conf/?$' "$(project_file .gitignore)"
	assert_success
}
