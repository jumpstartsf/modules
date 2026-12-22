#!/usr/bin/env bash
# Check a built dev image as an engineer would use it: the ordinary user, no
# way to gain rights, a repo mounted at /workspace.
#   images/dev/test.sh base|node|python|go|rust <image>
set -euo pipefail
target="$1" image="$2"
run() {
  echo "- $1"
  docker run --rm --user dev --security-opt no-new-privileges --workdir /tmp "$image" bash -euc "$2"
}

run "the tools every client needs" '
  git --version; prek --version; gitleaks version; gh --version | head -1
  aws --version; terraform version | head -1; less --version | head -1; ps --version'
run "nothing that widens the attack surface" '
  for c in sudo curl wget python3 ssh; do
    [ "$c" = python3 ] && [ -d /opt/python ] && continue
    ! command -v "$c" || { echo "$c is in the image"; exit 1; }
  done
  [ "$(id -u)" = 1000 ]; [ ! -w /etc/passwd ]'
run "a terminal loads the repo profile, and dev is on PATH" '
  export REPO_ROOT=/tmp/repo; mkdir -p $REPO_ROOT/.devcontainer
  echo "FROM_PROFILE=yes" > $REPO_ROOT/.devcontainer/profile.sh
  [ "$(bash -ic "echo \$FROM_PROFILE" 2>/dev/null)" = yes ]
  case ":$PATH:" in *:/workspace/.devcontainer/bin:*) ;; *) exit 1;; esac'
run "the hooks run without a network" '
  git init -q repo; cd repo; git config user.email a@example.com; git config user.name a
  cat > .pre-commit-config.yaml <<Y
repos:
  - repo: builtin
    hooks: [{ id: check-merge-conflict }]
  - repo: local
    hooks:
      - { id: secrets, name: secrets, entry: gitleaks git --pre-commit --redact --staged, language: system, pass_filenames: false }
      - { id: fmt, name: fmt, entry: terraform fmt, language: system, types: [terraform] }
Y
  prek install >/dev/null; echo ok > a; git add -A; git commit -qm one
  echo "aws_key = \"AKIA$(printf "Z7Q4M2X6K5R3T3WB")\"" > b; git add b
  ! git commit -qm two 2>/dev/null || { echo "a secret was committed"; exit 1; }'

echo "- login and doctor"
docker run --rm --user dev --network none --security-opt no-new-privileges --workdir /tmp \
  -v "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/test:/test:ro" "$image" bash /test/login.sh

case "$target" in
  base)
    echo "- VS Code's server starts, with its terminal and file watcher"
    server="$(mktemp -d)"
    trap 'docker rm --force vscode-test >/dev/null 2>&1 || true; rm -rf "$server"' EXIT
    arch="$(uname -m | sed 's/x86_64/x64/; s/aarch64/arm64/')"
    curl -fsSL "https://update.code.visualstudio.com/latest/server-linux-$arch/stable" | tar -xz -C "$server" --strip-components=1
    chmod 755 "$server"
    # Its other native modules are for the desktop app.
    docker run --rm --user dev -v "$server:/server:ro" "$image" bash -euc '
      modules="$(find /server -name pty.node -o -name watcher.node)"; [ -n "$modules" ]
      ! xargs ldd <<< "$modules" | grep "not found"'
    docker run --detach --name vscode-test --user dev -v "$server:/server:ro" --publish 127.0.0.1::8000 "$image" \
      /server/bin/code-server --host 0.0.0.0 --port 8000 --without-connection-token --accept-server-license-terms >/dev/null
    curl -fsS --retry 20 --retry-all-errors --retry-delay 1 --output /dev/null "http://$(docker port vscode-test 8000)/version" ||
      { docker logs vscode-test; exit 1; } ;;
  node)
    run "Node, npm and pnpm" '
      node --version; npm --version; pnpm --version
      mkdir a && cd a && echo "{\"name\":\"a\",\"private\":true,\"scripts\":{\"test\":\"node --test\"}}" > package.json
      echo "require(\"node:test\")(\"t\", () => {})" > a.test.js; pnpm test' ;;
  python)
    run "Python and uv" '
      python --version; python3 --version; uv --version
      uv init --quiet app; cd app; uv run --offline python -c "import ssl, sqlite3"' ;;
  go)
    run "Go, the race detector and golangci-lint" '
      go version; golangci-lint version
      [ "$(go env GOTOOLCHAIN)" = auto ]
      mkdir a && cd a && go mod init a 2>/dev/null
      printf "package a\n\nimport \"testing\"\n\nfunc TestA(t *testing.T) {}\n" > a_test.go
      go test -race ./...; golangci-lint run' ;;
  rust)
    run "Rust, clippy, rustfmt and rust-analyzer" '
      rustc --version; cargo --version; rust-analyzer --version; pkg-config --modversion openssl
      [ -w "$RUSTUP_HOME/toolchains" ]
      cargo init --quiet --name a a; cd a; cargo test --quiet; cargo clippy --quiet; cargo fmt --check' ;;
  *) echo "unknown target: $target" >&2; exit 2 ;;
esac

# One COPY line brings a second language.
if [ "$target" = node ]; then
  base="${image%:*}:base"
  if docker image inspect "$base" >/dev/null 2>&1; then
    printf 'FROM %s\nCOPY --from=%s /opt/node /opt/node\n' "$base" "$image" |
      docker build --quiet --tag "${image%:*}:copied" - >/dev/null
    docker run --rm --user dev "${image%:*}:copied" sh -c 'node --version && pnpm --version' >/dev/null
    echo "- Node copied onto another image works"
  fi
fi
echo "$image passed"
