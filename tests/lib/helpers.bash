# Common helpers for the bats test suites.
# Source-load with `load "$BATS_TEST_DIRNAME/../lib/helpers.bash"` from
# each .bats file that needs them.
#
# Convention: $PROJECT_ROOT is exported by tests/run.sh and points at the
# top of the repository. Tests reference files relative to it.

# Assert that `$status` is 0 and print `$output` on failure for fast
# diagnosis. Use after a bats `run <command>` call.
assert_success() {
	if [[ "$status" -ne 0 ]]; then
		echo "Expected exit 0, got $status. Output:" >&2
		echo "$output" >&2
		return 1
	fi
}

# Assert that `$status` is the given code.
assert_failure() {
	local expected=${1:-}
	if [[ -n "$expected" ]] && [[ "$status" -ne "$expected" ]]; then
		echo "Expected exit $expected, got $status. Output:" >&2
		echo "$output" >&2
		return 1
	elif [[ -z "$expected" ]] && [[ "$status" -eq 0 ]]; then
		echo "Expected non-zero exit, got 0. Output:" >&2
		echo "$output" >&2
		return 1
	fi
}

# Assert that `$output` contains the given substring.
assert_output_contains() {
	local needle=$1
	if ! grep -qF -- "$needle" <<<"$output"; then
		echo "Expected output to contain: $needle" >&2
		echo "Actual output:" >&2
		echo "$output" >&2
		return 1
	fi
}

# Assert that `$output` does NOT contain the given substring.
assert_output_not_contains() {
	local needle=$1
	if grep -qF -- "$needle" <<<"$output"; then
		echo "Expected output to NOT contain: $needle" >&2
		echo "Actual output:" >&2
		echo "$output" >&2
		return 1
	fi
}

# Resolve a project file given a path relative to the repo root. Lets
# tests refer to files without worrying about $PWD.
project_file() {
	echo "$PROJECT_ROOT/$1"
}
