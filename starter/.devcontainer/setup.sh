#!/usr/bin/env bash
# Runs once, when the container is created. Safe to run again.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

# Every hook in .pre-commit-config.yaml, now and later. All the hook types are
# installed, so a commit-msg or pre-push hook added later needs no new setup.
prek install --install-hooks \
  -t pre-commit -t pre-merge-commit -t prepare-commit-msg -t commit-msg -t pre-push

[ -f .env ] || echo "# Your own values, for this machine only. They win over .env.example." > .env

# Each service's dependencies, from its lock file.
.devcontainer/bin/dev install

echo "Ready. Next: dev login, then dev up"
