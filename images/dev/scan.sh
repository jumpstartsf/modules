#!/usr/bin/env bash
# Scan an image: fail on a High or Critical vulnerability that has a fix, warn
# about lesser ones, and say nothing about those with no fix yet. Exceptions,
# each with a reason and an end date, go in trivyignore.yaml.
#   images/dev/scan.sh <image> <trivy image> [remote]
# "remote" reads the image from its registry instead of from this machine.
set -euo pipefail
image="$1" trivy_image="$2" where="${3:-local}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
out="$(mktemp -d)"; trap 'rm -rf "$out"' EXIT

args=(--rm -v "$here:/conf:ro" -v "$out:/out")
src=(--input /out/image.tar)
if [ "$where" = remote ]; then
  src=("$image")
else
  docker save --output "$out/image.tar" "$image"
fi
docker run "${args[@]}" "$trivy_image" image "${src[@]}" --quiet --scanners vuln,secret \
  --ignore-unfixed --ignorefile /conf/trivyignore.yaml --format json --output /out/scan.json

jq -r '[.Results[]? | .Target as $t | (.Vulnerabilities // [])[]
    | {s: .Severity, line: "\(.Severity) \(.VulnerabilityID) \(.PkgName) \(.InstalledVersion) -> \(.FixedVersion) (\($t))"}]
  + [.Results[]? | .Target as $t | (.Secrets // [])[] | {s: "CRITICAL", line: "SECRET \(.RuleID) (\($t))"}]
  | unique | .[] | if .s == "HIGH" or .s == "CRITICAL" then "FAIL " + .line else "warn " + .line end' \
  "$out/scan.json" | tee "$out/lines"
if grep -q '^FAIL ' "$out/lines"; then
  echo "::error title=Trivy::$image has fixable High or Critical vulnerabilities, or a secret in a layer."
  exit 1
fi
if grep -q '^warn ' "$out/lines"; then
  echo "::warning title=Trivy::$image has $(grep -c '^warn ' "$out/lines") fixable finding(s) below High."
fi
