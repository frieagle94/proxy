# Makefile — common operator tasks for the DNS-filter VPS project.
# Run `make` (or `make help`) to list every target with a one-line
# description.
#
# Why this Makefile exists (vs typing the commands directly):
#   1. `make help` is a single, current source of truth for "what can I
#      do in this repo?".
#   2. Common arguments (compose file, host, service name) live in one
#      place — override on the CLI with VAR=value when you need to.
#   3. Tab-completion of make targets works in most shells.
#
# The Makefile is intended to run from EITHER side:
#   * Your laptop  — test targets, `clean*`, e2e probes (`make test-e2e
#                    HOST=...`).
#   * The VPS      — `deploy`, `up`/`down`/`restart`/`logs`/`pull`,
#                    `refresh-asns`, `backup`, `carrier-set`,
#                    `reload-firewall`.
# Targets that don't make sense in one context tend to fail loudly with
# a useful message rather than silently produce garbage.

SHELL := /bin/bash
MAKEFLAGS += --no-print-directory
.DEFAULT_GOAL := help
.NOTPARALLEL:

# ---- Tunables (override on the CLI: `make logs SERVICE=caddy`) --------------
SERVICE     ?=
HOST        ?=
BACKUP_DIR  ?= ./backups

# ---- Internal -----------------------------------------------------------------
COMPOSE      := docker compose
TEST_COMPOSE := docker compose -f tests/integration/compose.test.yml
RUN_TESTS    := ./tests/run.sh

# =============================================================================
# Help
# =============================================================================

.PHONY: help
help:  ## Show this help
	@awk 'BEGIN {FS = ":.*## "; printf "\nDNS-filter VPS — make targets\n\n"} \
		/^[a-zA-Z0-9_-]+:.*## / {printf "  \033[36m%-20s\033[0m %s\n", $$1, $$2}' \
		$(MAKEFILE_LIST)
	@echo ""
	@echo "Tunables: SERVICE=<name> HOST=<dns-or-ip> BACKUP_DIR=<path>"
	@echo ""

# =============================================================================
# Tests — run from your laptop (or in CI)
# =============================================================================

.PHONY: test
test:  ## Run static + unit + integration tests (the default suite)
	@$(RUN_TESTS) all

.PHONY: test-quick
test-quick:  ## Fast loop: static + unit (skips docker-compose spinup)
	@$(RUN_TESTS) static
	@$(RUN_TESTS) unit

.PHONY: test-static
test-static:  ## Static checks only (shellcheck, yamllint, nft -c, etc.)
	@$(RUN_TESTS) static

.PHONY: test-unit
test-unit:  ## Unit tests against mocked bgpq4/nft
	@$(RUN_TESTS) unit

.PHONY: test-integration
test-integration:  ## Bring up the stack via docker-compose and probe it
	@$(RUN_TESTS) integration

.PHONY: test-e2e
test-e2e:  ## Probe a live VPS (usage: make test-e2e HOST=adguard.example.com)
	@if [ -z "$(HOST)" ]; then \
		echo "Usage: make test-e2e HOST=adguard.example.com" >&2; \
		exit 2; \
	fi
	@$(RUN_TESTS) e2e $(HOST)

.PHONY: test-build
test-build:  ## Force a fresh rebuild of the test container image
	@docker build --no-cache -t proxy-tests:latest -f tests/Dockerfile tests

.PHONY: lint
lint: test-static  ## Alias for test-static

# =============================================================================
# Stack lifecycle — run on the VPS
# =============================================================================

.PHONY: deploy
deploy:  ## Run ./deploy.sh — VPS, as root
	@./deploy.sh

.PHONY: up
up:  ## docker compose up -d
	@$(COMPOSE) up -d

.PHONY: down
down:  ## docker compose down (volumes preserved)
	@$(COMPOSE) down

.PHONY: restart
restart:  ## Restart all containers (or one: make restart SERVICE=caddy)
	@$(COMPOSE) restart $(SERVICE)

.PHONY: pull
pull:  ## docker compose pull
	@$(COMPOSE) pull

.PHONY: update
update: pull up  ## Pull latest images + recreate containers

.PHONY: logs
logs:  ## Tail logs (one service: make logs SERVICE=adguard)
	@$(COMPOSE) logs -f --tail=200 $(SERVICE)

.PHONY: ps
ps:  ## docker compose ps
	@$(COMPOSE) ps

.PHONY: caddy-reload
caddy-reload:  ## Reload Caddy config without dropping connections
	@$(COMPOSE) exec caddy caddy reload --config /etc/caddy/Caddyfile

.PHONY: adguard-shell
adguard-shell:  ## Drop into a shell inside the AdGuard container
	@$(COMPOSE) exec adguard sh

# =============================================================================
# Day-2 operations — run on the VPS
# =============================================================================

.PHONY: refresh-asns
refresh-asns:  ## Manually re-pull Italian carrier ASN prefixes
	@sudo systemctl start refresh-carrier-asns.service
	@sudo journalctl -u refresh-carrier-asns.service -n 20 --no-pager

.PHONY: carrier-set
carrier-set:  ## Inspect the live carrier_v4 nftables set (count + first 20)
	@count=$$(sudo nft list set inet filter carrier_v4 | \
		grep -oE '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/[0-9]+' | wc -l); \
		echo "carrier_v4 has $$count prefixes"; \
		echo "First 20:"; \
		sudo nft list set inet filter carrier_v4 | \
			grep -oE '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/[0-9]+' | head -20

.PHONY: reload-firewall
reload-firewall:  ## Apply changes to nftables.conf
	@sudo systemctl reload nftables

.PHONY: backup
backup:  ## Snapshot AdGuard config to $(BACKUP_DIR)
	@if [ ! -d adguard ]; then \
		echo "No adguard/ directory found — run this on the deployed VPS." >&2; \
		exit 1; \
	fi
	@mkdir -p $(BACKUP_DIR)
	@stamp=$$(date +%Y%m%d-%H%M%S); \
		tar czf $(BACKUP_DIR)/adguard-$$stamp.tar.gz adguard/ && \
		echo "Saved $(BACKUP_DIR)/adguard-$$stamp.tar.gz"

.PHONY: status
status:  ## One-shot status check: services + carrier set + ps
	@echo "==> systemd units"; \
		systemctl is-active nftables refresh-carrier-asns.timer fail2ban 2>/dev/null || true
	@echo "==> carrier_v4 prefix count"; \
		sudo nft list set inet filter carrier_v4 2>/dev/null | \
			grep -oE '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/[0-9]+' | wc -l
	@echo "==> docker compose ps"; \
		$(COMPOSE) ps

# =============================================================================
# Cleanup
# =============================================================================

.PHONY: clean
clean:  ## Remove test artifacts (does NOT touch the production stack)
	@$(TEST_COMPOSE) down -v 2>/dev/null || true
	@find /tmp -maxdepth 1 -name 'tmp.*' -mmin +60 -delete 2>/dev/null || true

.PHONY: clean-all
clean-all: clean  ## Also remove the test Docker image
	@docker image rm proxy-tests:latest 2>/dev/null || true
