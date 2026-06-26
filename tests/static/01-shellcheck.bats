#!/usr/bin/env bats
# Static tier: shellcheck on every shell script in the repo.
#
# shellcheck-clean is non-negotiable because the deploy script runs on
# someone else's machine where small bash mistakes can lock them out or
# silently fail. We treat warnings as errors (--severity=warning).

load "$BATS_TEST_DIRNAME/../lib/helpers.bash"

@test "shellcheck: deploy.sh" {
	run shellcheck --severity=warning "$(project_file deploy.sh)"
	assert_success
}

@test "shellcheck: scripts/refresh-carrier-asns.sh" {
	run shellcheck --severity=warning "$(project_file scripts/refresh-carrier-asns.sh)"
	assert_success
}

@test "shellcheck: tests/run.sh" {
	run shellcheck --severity=warning "$(project_file tests/run.sh)"
	assert_success
}

@test "shellcheck: every shell file under tests/" {
	# Discover all .sh files under tests/ (excluding mocks, which are
	# scripts but exercise pathological patterns deliberately).
	mapfile -t scripts < <(find "$PROJECT_ROOT/tests" -name '*.sh' -not -path '*/mocks/*')
	for s in "${scripts[@]}"; do
		run shellcheck --severity=warning "$s"
		if [[ "$status" -ne 0 ]]; then
			echo "shellcheck failed on: $s" >&2
			echo "$output" >&2
			return 1
		fi
	done
}
