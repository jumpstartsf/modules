#!/usr/bin/env bash
# Packs a version for npm, unless apps would get nothing new from it:
#   ./pack.sh <version> <folder>
# The folder stays empty when the newest version on npm holds the same code, or
# when npm doesn't have the package yet: a person publishes the first version.
# Changes to the README, the tests or the build tools wait for the next version.
# The version a person published, 0.x, is always followed by a release's.
set -euo pipefail
version="${1:?usage: pack.sh <version> <folder>}" out="${2:?usage: pack.sh <version> <folder>}"
mkdir -p "$out" && out="$(cd "$out" && pwd)"
cd "$(dirname "${BASH_SOURCE[0]}")"
name=$(node -p 'require("./package.json").name')
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

if ! answer=$(npm view "$name" version --json 2>&1); then
  if grep -q E404 <<<"$answer"; then echo "$name isn't on npm yet, see README.md"; exit 0; fi
  echo "$answer" >&2; exit 1
fi

# What an app gets from a package file, without what changes in every version.
contents() {
  mkdir "$work/$2" && tar -xzf "$1" -C "$work/$2" --strip-components=1
  rm -f "$work/$2/README.md"
  node -e '
    const fs = require("node:fs"), file = process.argv[1];
    const { version, devDependencies, scripts, ...rest } = JSON.parse(fs.readFileSync(file));
    fs.writeFileSync(file, JSON.stringify(rest, null, 2));' "$work/$2/package.json"
}

npm version "$version" --no-git-tag-version --allow-same-version >/dev/null
mkdir "$work/ours" "$work/theirs"
npm pack --silent --pack-destination "$work/ours" >/dev/null
(cd "$work/theirs" && npm pack --silent "$name" >/dev/null)
contents "$work"/ours/*.tgz new
contents "$work"/theirs/*.tgz old

if diff -r "$work/old" "$work/new" && [[ "$answer" != '"0.'* ]]; then echo "Nothing new for apps in $version"; exit 0; fi
mv "$work"/ours/*.tgz "$out/"
echo "Packed $name $version"
