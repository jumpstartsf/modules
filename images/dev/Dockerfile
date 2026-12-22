# The dev images clients start their .devcontainer/Dockerfile from: a small
# base with the tools every client needs, and one image per language on top.
# Each target below is published under its own tag (README.md):
#
#   base -> dev:1   node -> dev:1-node   python -> dev:1-python
#   go -> dev:1-go  rust -> dev:1-rust
#
# Every toolchain sits in one folder under /opt that is already on the base's
# PATH, so a client adds a second language with one COPY --from line.
#
# Official images float within a major or minor version, so the weekly rebuild
# picks up their patches. Other tools are pinned; Dependabot moves them.

FROM ghcr.io/gitleaks/gitleaks:v8.30.1 AS gitleaks
FROM ghcr.io/j178/prek:0.6.2 AS prek
# The version CI runs (terraform_version in reusable-workflows).
FROM hashicorp/terraform:1.17.2 AS terraform
FROM amazon/aws-cli:2.44.6 AS aws
# Not needed at a terminal: tab completion and the help pages' examples.
RUN rm -r /usr/local/aws-cli/v2/current/bin/aws_completer \
          /usr/local/aws-cli/v2/current/dist/aws_completer \
          /usr/local/aws-cli/v2/current/dist/awscli/examples

# Tools that need a download. Nothing here ships except what is copied out.
FROM debian:trixie-slim AS tools
ADD https://cli.github.com/packages/githubcli-archive-keyring.gpg /etc/apt/keyrings/github.gpg
RUN set -eu; \
    apt-get update; apt-get install -y --no-install-recommends ca-certificates; \
    chmod 644 /etc/apt/keyrings/github.gpg; \
    echo "deb [signed-by=/etc/apt/keyrings/github.gpg] https://cli.github.com/packages stable main" \
      > /etc/apt/sources.list.d/github.list; \
    apt-get update; apt-get install -y --no-install-recommends gh

# ---- base --------------------------------------------------------------------
FROM debian:trixie-slim AS base
LABEL org.opencontainers.image.source=https://github.com/jumpstartsf/modules \
      org.opencontainers.image.description="Jumpstart dev container images" \
      org.opencontainers.image.licenses=Elastic-2.0

# Git and what its commands and editors need. libatomic1 is for Node, wherever
# a client copies it. No sudo, curl, Python or SSH client.
RUN set -eu; \
    apt-get update; apt-get upgrade -y; \
    apt-get install -y --no-install-recommends \
      ca-certificates git less libatomic1 libstdc++6 procps; \
    rm -rf /var/lib/apt/lists/*; \
    useradd --create-home --shell /bin/bash --uid 1000 dev; \
    install -d -o dev -g dev /workspace /home/dev/.claude /home/dev/.config /home/dev/.aws; \
    git config --system safe.directory /workspace

COPY --from=aws /usr/local/aws-cli /usr/local/aws-cli
COPY --from=tools /usr/bin/gh /usr/local/bin/gh
COPY --from=gitleaks /usr/bin/gitleaks /usr/local/bin/gitleaks
COPY --from=prek /prek /usr/local/bin/prek
COPY --from=terraform /bin/terraform /usr/local/bin/terraform
RUN ln -s /usr/local/aws-cli/v2/current/bin/aws /usr/local/bin/aws

# Anthropic's signed packages, so a client installs claude-code by name.
ADD --chmod=644 https://downloads.claude.ai/keys/claude-code.asc /etc/apt/keyrings/claude-code.asc
RUN echo "deb [signed-by=/etc/apt/keyrings/claude-code.asc] https://downloads.claude.ai/claude-code/apt/stable stable main" \
      > /etc/apt/sources.list.d/claude-code.list

# The client's repo is mounted at /workspace. Its own `dev` command comes last
# on PATH, so nothing in a repo can stand in for a system command.
ENV REPO_ROOT=/workspace \
    RUSTUP_HOME=/opt/rust/rustup \
    PATH=/opt/node/bin:/opt/python/bin:/opt/go/bin:/opt/rust/bin:$PATH:/home/dev/go/bin:/home/dev/.cargo/bin:/home/dev/.local/bin:/workspace/.devcontainer/bin

# Every terminal loads the repo's own profile.
RUN echo '[ ! -f "${REPO_ROOT:-}/.devcontainer/profile.sh" ] || . "$REPO_ROOT/.devcontainer/profile.sh"' \
      >> /etc/bash.bashrc
WORKDIR /workspace

# ---- node --------------------------------------------------------------------
FROM node:26-trixie-slim AS node-toolchain
RUN set -eu; npm install --global --allow-scripts=pnpm pnpm@12; rm /usr/local/bin/nodejs /usr/local/bin/docker-entrypoint.sh

FROM base AS node
COPY --from=node-toolchain /usr/local/bin /opt/node/bin
COPY --from=node-toolchain /usr/local/lib/node_modules /opt/node/lib/node_modules

# ---- python ------------------------------------------------------------------
FROM ghcr.io/astral-sh/uv:0.14.0 AS uv

FROM base AS python
COPY --from=uv /uv /uvx /opt/python/bin/
# Only for this step: the versions uv fetches later go in the user's home.
RUN UV_PYTHON_INSTALL_DIR=/opt/python/versions UV_PYTHON_BIN_DIR=/opt/python/bin \
    uv python install --no-cache --default 3.14

# ---- go ----------------------------------------------------------------------
FROM golang:1.27-trixie AS go-toolchain
FROM golangci/golangci-lint:v2.16.0 AS golangci-lint

FROM base AS go
# The race detector needs a C compiler.
RUN set -eu; \
    apt-get update; apt-get install -y --no-install-recommends gcc libc6-dev; \
    rm -rf /var/lib/apt/lists/*
COPY --from=go-toolchain /usr/local/go /opt/go
COPY --from=golangci-lint /usr/bin/golangci-lint /opt/go/bin/golangci-lint

# ---- rust --------------------------------------------------------------------
FROM rust:1-slim-trixie AS rust-toolchain
RUN rustup component add clippy rustfmt rust-analyzer rust-src

FROM base AS rust
RUN set -eu; \
    apt-get update; \
    apt-get install -y --no-install-recommends gcc libc6-dev libssl-dev pkg-config; \
    rm -rf /var/lib/apt/lists/*
# The dev user owns the toolchains, so rustup can add the one a repo asks for.
COPY --from=rust-toolchain --chown=dev:dev /usr/local/rustup /opt/rust/rustup
COPY --from=rust-toolchain /usr/local/cargo/bin /opt/rust/bin
