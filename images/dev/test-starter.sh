#!/usr/bin/env bash
# Set up a repo from starter/ and one sample service, and use it as an engineer
# would: open the dev container, test, commit, run the service, change it, and
# build the image for AWS.
#   images/dev/test-starter.sh node|python|go|rust
# Needs jumpstart-dev:<language> from build.sh.
set -euo pipefail
language="${1:?usage: test-starter.sh node|python|go|rust}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
trivy_image=ghcr.io/aquasecurity/trivy:0.76.2@sha256:8f6bb947dbc528902e11f2f5be52f7b519f6a39d5d148f41166f2040499768fb
step() { echo "- $language: $1"; }

repo="$(mktemp -d)"; chmod 755 "$repo"   # so Compose, run as you, can read what the container's user owns
export COMPOSE_FILE="$repo/.devcontainer/compose.yaml" COMPOSE_PROJECT_NAME="starter-$language" DEV_PORT=0
own() { docker run --rm --user root -v "$repo:/repo" "jumpstart-dev:$language" chown -R "$1" /repo; }
clean() {
  local result=$?
  [ "$result" = 0 ] || docker compose logs --tail 50 || true
  docker rm --force "$COMPOSE_PROJECT_NAME-image" >/dev/null 2>&1 || true
  docker compose down --volumes --timeout 2 >/dev/null 2>&1 || true
  own "$(id -u):$(id -g)" && rm -rf "$repo"
}
trap clean EXIT

step "the repo"
cp -R "$here/../../starter/." "$repo"
mkdir "$repo/services"; mv "$repo/samples/$language" "$repo/services/api"; rm -r "$repo/samples"
grep -rlE 'JUMPSTART_OWNER|<code repo>' "$repo" | xargs sed -i 's/JUMPSTART_OWNER/jumpstartsf/g; s/<code repo>/app/g'
sed -i "s#^FROM ghcr.io/jumpstartsf/dev:1-node#FROM ghcr.io/jumpstartsf/dev:1-$language#" "$repo/.devcontainer/Dockerfile"
docker tag "jumpstart-dev:$language" "ghcr.io/jumpstartsf/dev:1-$language"
if [ "$language" = node ]; then   # the agents and Redis, switched on
  sed -i 's/^# RUN npm install/RUN npm install/' "$repo/.devcontainer/Dockerfile"
  sed -i 's/^  # cache:/  cache:/; s/^  #   image: \(.*valkey\)/    image: \1/' "$repo/.devcontainer/compose.yaml"
  sed -i 's/^# REDIS_URL/REDIS_URL/' "$repo/.env.example"
fi
git -C "$repo" init -q -b main
git -C "$repo" add -A
git -C "$repo" -c user.name=t -c user.email=t@example.com commit -qm "Start"
own 1000:1000

inside() { docker compose exec -T dev "$@"; }
step "the container starts and sets itself up"
# AWS's public registry limits how much one address can pull, and CI machines share
# theirs. Its docker/library is a copy of Docker Hub's, so take it from there instead.
grep -hoE 'public\.ecr\.aws/docker/library/[a-z]+:[A-Za-z0-9._-]+' "$COMPOSE_FILE" "$repo/services/api/Dockerfile" | sort -u | while read -r image; do
  ! docker image inspect "$image" >/dev/null 2>&1 || continue
  if ! said="$(docker pull --quiet "$image" 2>&1)"; then
    echo "$said"; grep -q toomanyrequests <<< "$said"
    hub="docker.io/library/${image##*/}"
    docker pull --quiet "$hub"; docker tag "$hub" "$image"
  fi
done
for try in 1 2 3 4; do docker compose pull --quiet --ignore-buildable --policy missing && break; sleep "$((try * 10))"; done
docker compose up --detach --build --wait
inside bash .devcontainer/setup.sh
inside bash -ic '[ "$DB_HOST" = db ] && [ "$(command -v dev)" = /workspace/.devcontainer/bin/dev ]'
inside claude --version
if [ "$language" = node ]; then inside codex --version; inside copilot --version; fi

step "dev test and dev hooks, as CI runs them"
inside bash -c 'dev test && dev hooks'

step "commits run the hooks"
inside bash -euc '
  git config --global user.name t; git config --global user.email t@example.com
  echo "aws_key = \"AKIA$(printf Z7Q4M2X6K5R3T3WB)\"" > leak.txt; git add leak.txt
  if git commit -qm leak 2>/dev/null; then echo "a secret was committed"; exit 1; fi
  git rm -q --cached leak.txt; rm leak.txt
  printf "locals {\n  a = 1\n  long = 2\n}\n" > a.tf; git add a.tf
  if git commit -qm unformatted 2>/dev/null; then echo "an unformatted file was committed"; exit 1; fi
  git add a.tf; git commit -qm formatted'

step "dev doctor sees everything but the sign-ins"
report="$(inside dev doctor || true)"; echo "$report"
[ "$(grep -c '^FIX' <<< "$report")" = 2 ]
grep -q '^FIX   signed in to GitHub' <<< "$report"; grep -q '^FIX   signed in to AWS' <<< "$report"
[ "$language" != node ] || grep -q '^ok    Redis answers' <<< "$report"

step "dev up runs the service, and again after a change"
until_says() {   # what, from where, for how many seconds
  local end=$((SECONDS + $3))
  until curl -fsS --max-time 2 "http://$2/healthz" 2>/dev/null | grep "$1" >/dev/null; do
    [ "$SECONDS" -lt "$end" ] || { echo "no \"$1\" from /healthz"; inside cat /tmp/up.log; return 1; }
    sleep 1
  done
}
docker compose exec --detach dev bash -c 'dev up > /tmp/up.log 2>&1'
address="$(docker compose port dev 8080)"
until_says ok "$address" 120
curl -fsS "http://$address/notes" -H 'content-type: application/json' -d '{"text":"hello"}' | grep hello >/dev/null
curl -fsS "http://$address/notes" | grep hello >/dev/null
inside bash -c "grep -rl --include=*.{ts,py,go,rs} --exclude-dir={node_modules,.venv,target} '\"ok\"' services/api | xargs sed -i 's/\"ok\"/\"changed\"/'"
until_says changed "$address" 60

step "the image for AWS runs, and scans clean"
docker build --quiet --tag "$COMPOSE_PROJECT_NAME" "$repo/services/api"
docker run --detach --name "$COMPOSE_PROJECT_NAME-image" --network "${COMPOSE_PROJECT_NAME}_default" --publish 127.0.0.1::8080 \
  --read-only --cap-drop ALL -e PGSSLMODE=disable -e DB_HOST=db -e DB_PORT=5432 -e DB_NAME=app -e DB_USER=app -e DB_PASSWORD=password \
  "$COMPOSE_PROJECT_NAME" >/dev/null
address="$(docker port "$COMPOSE_PROJECT_NAME-image" 8080)"
until_says changed "$address" 30 || { docker logs "$COMPOSE_PROJECT_NAME-image"; exit 1; }
curl -fsS "http://$address/notes" | grep hello >/dev/null
[ "$(docker inspect --format '{{.Config.User}}' "$COMPOSE_PROJECT_NAME")" != "" ]
"$here/scan.sh" "$COMPOSE_PROJECT_NAME" "$trivy_image"
docker image inspect --format "$language service: {{.Size}} bytes" "$COMPOSE_PROJECT_NAME"
echo "$language starter passed"
