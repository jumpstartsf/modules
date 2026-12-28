#!/usr/bin/env bash
# Puts what github.com/jumpstartsf/starter holds into an empty folder:
#   template/build.sh <folder>
# That is starter/ with a README, Jumpstart's name filled in, and the workflows
# in .github.off/, so that nothing runs in a new copy before it is set up.
set -euo pipefail
out="${1:?usage: template/build.sh <folder>}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

mkdir -p "$out"
[ -z "$(ls -A "$out")" ] || { echo "$out isn't empty" >&2; exit 1; }
cp -R "$here/../starter/." "$out"
cp "$here/README.md" "$out/README.md"
mv "$out/.github" "$out/.github.off"
grep -rl JUMPSTART_OWNER "$out" | xargs sed -i 's/JUMPSTART_OWNER/jumpstartsf/g'
# The dev container works before anything is filled in.
sed -i 's/<code repo>/app/g' "$out/.devcontainer/compose.yaml" "$out/.devcontainer/devcontainer.json"

if [ -e "$out/.github" ] || grep -rn 'JUMPSTART_OWNER\|<code repo>' "$out" --exclude=jumpstart.yaml; then
  echo "The template isn't ready to publish" >&2; exit 1
fi
