# Test environment: everything needed to run the `static` and `unit` tiers.
#
# Built and cached by tests/run.sh on first invocation. The image is
# intentionally NOT slim — we trade a few hundred MB of image size for
# having every linter/validator available without per-test setup.
#
# Tools installed:
#   * bash, bats         — test framework
#   * shellcheck         — shell linter
#   * yamllint           — yaml linter
#   * nftables           — nft binary for `-c -f` syntax check
#   * systemd            — systemd-analyze for unit-file validation
#   * caddy              — caddy validate against the Caddyfiles
#   * docker-ce-cli      — `docker compose config` validates the compose
#     + compose-plugin     file via the mounted host socket
#   * file, ca-certs     — generic utilities
#
# What's NOT here:
#   * bgpq4: unit tests mock it; we don't exercise the real binary in
#     containerised tests.

FROM debian:12-slim

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
	&& apt-get install -y --no-install-recommends \
		bash \
		bats \
		caddy \
		ca-certificates \
		coreutils \
		curl \
		file \
		gnupg \
		grep \
		nftables \
		shellcheck \
		systemd \
		yamllint \
	&& install -m 0755 -d /etc/apt/keyrings \
	&& curl -fsSL https://download.docker.com/linux/debian/gpg \
		| gpg --dearmor -o /etc/apt/keyrings/docker.gpg \
	&& chmod a+r /etc/apt/keyrings/docker.gpg \
	&& echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/debian bookworm stable" \
		> /etc/apt/sources.list.d/docker.list \
	&& apt-get update \
	&& apt-get install -y --no-install-recommends \
		docker-ce-cli \
		docker-compose-plugin \
	&& rm -rf /var/lib/apt/lists/*

WORKDIR /workspace
