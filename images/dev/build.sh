#!/usr/bin/env bash
# Build one dev image for this machine's architecture, test it, and scan it.
#   images/dev/build.sh base|node|python|go|rust
# Leaves the image as jumpstart-dev:<target>. Needs Docker and jq.
set -euo pipefail
target="${1:?usage: build.sh base|node|python|go|rust}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
image="jumpstart-dev:$target"
# Scans run with the scanner container-build uses.
trivy_image=ghcr.io/aquasecurity/trivy:0.76.2@sha256:8f6bb947dbc528902e11f2f5be52f7b519f6a39d5d148f41166f2040499768fb

docker build --pull --target "$target" --tag "$image" "$here"
"$here/test.sh" "$target" "$image"
"$here/scan.sh" "$image" "$trivy_image"
docker image inspect --format "$image: {{.Size}} bytes" "$image"
