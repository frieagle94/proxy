#!/usr/bin/env bats
# Static tier: `bash -n` quick parse on every shell script.
#
# Catches syntax-level issues that shellcheck might miss in some edge
# cases (and runs faster, useful for git pre-commit).

load "$BATS_TEST_DIRNAME/../lib/helpers.bash"

@test "bash -n: deploy.sh" {
	run bash -n "$(project_file deploy.sh)"
	assert_success
}

@test "bash -n: scripts/refresh-carrier-asns.sh" {
	run bash -n "$(project_file scripts/refresh-carrier-asns.sh)"
	assert_success
}

@test "bash -n: every shell file under tests/" {
	mapfile -t scripts < <(find "$PROJECT_ROOT/tests" -name '*.sh')
	for s in "${scripts[@]}"; do
		run bash -n "$s"
		if [[ "$status" -ne 0 ]]; then
			echo "bash -n failed on: $s" >&2
			echo "$output" >&2
			return 1
		fi
	done
}
