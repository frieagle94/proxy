#!/usr/bin/env bats
# Static tier: yamllint on docker-compose.yml and the integration overlay.
#
# Config lives in tests/.yamllint — we relax line-length and document-start
# from the strict defaults; everything else is the upstream default rule
# set.

load "$BATS_TEST_DIRNAME/../lib/helpers.bash"

YAMLLINT_CONFIG="$BATS_TEST_DIRNAME/../.yamllint"

@test "yamllint: docker-compose.yml" {
	run yamllint -c "$YAMLLINT_CONFIG" "$(project_file docker-compose.yml)"
	assert_success
}

@test "yamllint: tests/integration/compose.test.yml" {
	run yamllint -c "$YAMLLINT_CONFIG" "$(project_file tests/integration/compose.test.yml)"
	assert_success
}
