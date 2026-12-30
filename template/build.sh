#!/usr/bin/env bash
# Puts what github.com/jumpstartsf/starter holds into an empty folder:
#   template/build.sh <folder> <modules release> <workflows release> <github-access-app release>
# That is starter/ with a README, Jumpstart's name filled in, exact releases in
# place of v1, and the workflows in .github.off/, so that nothing runs in a new
# copy before it is set up.
set -euo pipefail
usage="usage: template/build.sh <folder> <modules release> <workflows release> <github-access-app release>"
out="${1:?$usage}" modules="${2:?$usage}" workflows="${3:?$usage}" access="${4:?$usage}"
for v in "$modules" "$workflows" "$access"; do
  [[ "$v" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "$v isn't a release, like v1.2.3" >&2; exit 1; }
done
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

mkdir -p "$out"
[ -z "$(ls -A "$out")" ] || { echo "$out isn't empty" >&2; exit 1; }
cp -R "$here/../starter/." "$out"
cp "$here/README.md" "$out/README.md"
mv "$out/.github" "$out/.github.off"
grep -rl JUMPSTART_OWNER "$out" | xargs sed -i 's/JUMPSTART_OWNER/jumpstartsf/g'
# A copy runs the releases it names, until a pull request moves them.
find "$out" -name '*.tf' -exec sed -i -e "s#\(jumpstartsf/modules\.git//[^?]*?ref=\)v1\"#\1$modules\"#" \
  -e "s#\(jumpstartsf/github-access-app\.git//[^?]*?ref=\)v1\"#\1$access\"#" {} +
sed -i "s#\(uses: jumpstartsf/reusable-workflows/.*@\)v1\$#\1$workflows#" "$out"/.github.off/workflows/*.yml
sed -i "/repository: jumpstartsf\/reusable-workflows$/{n;s/\(ref: \)v1\$/\1$workflows/}" "$out"/.github.off/workflows/*.yml
# The dev container works before anything is filled in.
sed -i 's/<code repo>/app/g' "$out/.devcontainer/compose.yaml" "$out/.devcontainer/devcontainer.json"

if [ -e "$out/.github" ] || grep -rn 'JUMPSTART_OWNER\|<code repo>' "$out" --exclude=jumpstart.yaml || grep -rnE 'ref=v1"|reusable-workflows/.*@v1( |$)|ref: v1$' "$out"; then
  echo "The template isn't ready to publish" >&2; exit 1
fi
