#!/usr/bin/env bash
# tests/run.sh — test runner for the DNS-filter VPS project.
#
# Tiers:
#   static       — lint/syntax across every file (containerised)
#   unit         — refresh-carrier-asns.sh against mocks (containerised)
#   integration  — bring up the stack via docker-compose (host docker)
#   e2e <host>   — probes against a deployed VPS (no docker)
#   all          — static + unit + integration (default if no args)
#
# Usage:
#   ./tests/run.sh
#   ./tests/run.sh static
#   ./tests/run.sh unit integration
#   ./tests/run.sh e2e adguard.example.com
#
# The first invocation builds the test container; later runs reuse the
# Docker layer cache and start in <1 second.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
IMAGE_TAG="proxy-tests:latest"

# Cosmetic: colourise PASS / FAIL when stdout is a TTY.
if [[ -t 1 ]]; then
	GREEN='\033[0;32m'
	RED='\033[0;31m'
	YELLOW='\033[0;33m'
	BOLD='\033[1m'
	RESET='\033[0m'
else
	GREEN=''
	RED=''
	YELLOW=''
	BOLD=''
	RESET=''
fi

log() { printf '%b\n' "$*"; }
header() { log "${BOLD}== $* ==${RESET}"; }
fail() { log "${RED}FAIL${RESET}: $*"; exit 1; }
warn() { log "${YELLOW}WARN${RESET}: $*"; }

# ---------------------------------------------------------------------------
# Docker availability + socket discovery
# ---------------------------------------------------------------------------
# Where the docker socket actually lives on the host. Docker Desktop on
# macOS may use either /var/run/docker.sock (legacy symlink, default on)
# or ~/.docker/run/docker.sock (when the legacy symlink is disabled).
# We probe both and use whichever exists.
detect_docker_socket() {
	local candidates=(
		/var/run/docker.sock
		"$HOME/.docker/run/docker.sock"
	)
	# Honour DOCKER_HOST if explicitly set to a unix socket.
	if [[ -n "${DOCKER_HOST:-}" ]] && [[ "$DOCKER_HOST" == unix://* ]]; then
		candidates=("${DOCKER_HOST#unix://}" "${candidates[@]}")
	fi
	local sock
	for sock in "${candidates[@]}"; do
		if [[ -S "$sock" ]]; then
			echo "$sock"
			return 0
		fi
	done
	return 1
}

require_docker() {
	if ! docker info >/dev/null 2>&1; then
		fail "Docker daemon is not reachable.
       On macOS:  open Docker Desktop (or run 'open -a Docker') and wait for it to boot.
       On Linux:  sudo systemctl start docker
       After it's running, re-run this command."
	fi
}

# ---------------------------------------------------------------------------
# Container image build (cached)
# ---------------------------------------------------------------------------
build_image() {
	require_docker
	if docker image inspect "$IMAGE_TAG" >/dev/null 2>&1; then
		# Already built. Docker's build cache is layered on top, so even
		# if Dockerfile changed, `docker build` below is cheap. But for
		# zero-change reruns we skip even the daemon round-trip.
		return
	fi
	header "Building test container ($IMAGE_TAG)"
	docker build -t "$IMAGE_TAG" -f "$SCRIPT_DIR/Dockerfile" "$SCRIPT_DIR"
}

# Run a command inside the test container with the project bind-mounted at
# /workspace. The host's docker socket is forwarded into the container
# (always exposed at /var/run/docker.sock inside) so `docker compose
# config` works from the bats tests.
#
# `--cap-add NET_ADMIN` is needed because `nft -c -f` (check mode) still
# initialises a netlink cache from the kernel's nftables subsystem, and
# without the capability it errors with "Operation not permitted".
in_container() {
	local host_sock
	host_sock=$(detect_docker_socket) || host_sock=/var/run/docker.sock
	docker run --rm \
		--cap-add NET_ADMIN \
		-v "$PROJECT_ROOT:/workspace" \
		-v "$host_sock:/var/run/docker.sock" \
		-e PROJECT_ROOT=/workspace \
		"$IMAGE_TAG" \
		"$@"
}

# ---------------------------------------------------------------------------
# Tier runners
# ---------------------------------------------------------------------------
run_static() {
	header "Static checks"
	build_image
	in_container bats /workspace/tests/static
}

run_unit() {
	header "Unit tests"
	build_image
	in_container bats /workspace/tests/unit
}

run_integration() {
	header "Integration tests"
	# Integration tests run on the host docker daemon because they need
	# to start the actual AdGuard + Caddy containers via docker-compose.
	# Bats must be available on the host. On macOS: `brew install bats-core`.
	require_docker
	if ! command -v bats >/dev/null 2>&1; then
		fail "bats not installed on host. Install with: brew install bats-core (macOS) or apt install bats (Linux)."
	fi
	export PROJECT_ROOT
	bats "$SCRIPT_DIR/integration"
}

run_e2e() {
	local target="${1:-}"
	if [[ -z "$target" ]]; then
		fail "e2e tier requires a target host: ./tests/run.sh e2e <host>"
	fi
	header "E2E probes against $target"
	"$SCRIPT_DIR/e2e/probe-all.sh" "$target"
}

# ---------------------------------------------------------------------------
# Dispatch
# ---------------------------------------------------------------------------
if [[ $# -eq 0 ]]; then
	set -- all
fi

# Walk through args in order. Special-case 'e2e' to consume the next arg
# as the target host.
while [[ $# -gt 0 ]]; do
	case "$1" in
		static)       run_static; shift ;;
		unit)         run_unit; shift ;;
		integration)  run_integration; shift ;;
		e2e)          run_e2e "${2:-}"; shift; shift || true ;;
		all)
			run_static
			run_unit
			run_integration
			shift
			;;
		-h|--help)
			grep -E '^# ' "$0" | sed 's/^# \{0,1\}//'
			exit 0
			;;
		*)
			fail "Unknown tier: $1 (try: static, unit, integration, e2e, all)"
			;;
	esac
done

log "${GREEN}All requested tiers passed.${RESET}"
