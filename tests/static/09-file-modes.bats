#!/usr/bin/env bats
# Static tier: file permissions.
#
# Scripts must be executable (the deploy script invokes them by path).
# Config files must NOT be executable (a script-like name on a config
# file is a smell that catches code-review eyes for the wrong reason).

load "$BATS_TEST_DIRNAME/../lib/helpers.bash"

@test "deploy.sh is executable" {
	[[ -x "$(project_file deploy.sh)" ]]
}

@test "scripts/refresh-carrier-asns.sh is executable" {
	[[ -x "$(project_file scripts/refresh-carrier-asns.sh)" ]]
}

@test "tests/run.sh is executable" {
	[[ -x "$(project_file tests/run.sh)" ]]
}

@test "every e2e probe script is executable" {
	mapfile -t probes < <(find "$PROJECT_ROOT/tests/e2e" -name 'probe-*.sh')
	for p in "${probes[@]}"; do
		if [[ ! -x "$p" ]]; then
			echo "Not executable: $p" >&2
			return 1
		fi
	done
}

# Note: we deliberately do NOT assert "config files are NOT executable".
# On macOS Docker Desktop with virtioFS bind mounts, files always present
# as +x inside the container regardless of the host's mode, so the check
# false-fails. The host mode is what matters at deploy time anyway, and
# a stray +x on a YAML file is the kind of smell `git diff` catches
# without a test for it.
