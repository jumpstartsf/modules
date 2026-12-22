#!/usr/bin/env bash
# jumpstart-login and jumpstart-doctor against stand-ins for GitHub and AWS.
# Runs inside a dev image (test.sh): no network, no accounts.
set -euo pipefail
export HOME; HOME="$(mktemp -d)"
stubs="$(mktemp -d)"
export REPO_ROOT; REPO_ROOT="$(mktemp -d)"
fail() { echo "FAILED: $1"; cat "$HOME/.aws/config" 2>/dev/null; exit 1; }

cat > "$stubs/gh" <<'S'
#!/usr/bin/env bash
case "$*" in
  "auth status"*) [ -e "$HOME/signed-in" ] ;;
  "auth login"*)  touch "$HOME/signed-in" ;;
  *variables/AWS_SSO_START_URL*) [ "$2" = repos/acme/app/actions/variables/AWS_SSO_START_URL ] && echo https://ssoins-0123.portal.us-west-2.app.aws ;;
  *variables/AWS_REGION*) echo us-west-2 ;;
  *".name // .login"*) echo "Ana Diaz" ;;
  *noreply*) echo 7+ana@users.noreply.github.com ;;
  "api user --jq .login") echo ana ;;
  *) echo "unexpected: gh $*" >&2; exit 1 ;;
esac
S
cat > "$stubs/aws" <<'S'
#!/usr/bin/env bash
case "$*" in
  "sso login --sso-session jumpstart"*)
    grep -q '^sso_start_url = https://ssoins-0123' "$HOME/.aws/config" || exit 1
    mkdir -p "$HOME/.aws/sso/cache"
    echo '{"startUrl": "x", "accessToken": "t0ken", "expiresAt": "2030-01-01T00:00:00Z"}' > "$HOME/.aws/sso/cache/$(printf %s jumpstart | sha1sum | cut -d' ' -f1).json" ;;
  "sso list-accounts"*)
    [[ "$*" =~ file://([^ ]+) ]] && [ "$(cat "${BASH_REMATCH[1]}")" = t0ken ] || exit 1
    printf '111111111111\tacme-dev\n222222222222\tacme-prod\n'
    [ -e "$HOME/no-sandbox" ] || printf '333333333333\tacme-sandbox-ana\n' ;;
  *"--account-id 111111111111"*) printf 'aws-dev-power-ps\taws-dev-read-ps\n' ;;
  *"--account-id"*) echo one-ps ;;
  "sts get-caller-identity") ;;
  *) echo "unexpected: aws $*" >&2; exit 1 ;;
esac
S
chmod +x "$stubs"/*
export PATH="$stubs:$PATH"

cd "$REPO_ROOT"; git init -q .
git remote add origin git@github.com:acme/app.git
mkdir -p "$HOME/.aws"; printf '[profile mine]\nregion = eu-west-1\n' > "$HOME/.aws/config"
section() { sed -n "/^\[$1\]\$/,/^\$/p" "$HOME/.aws/config"; }

jumpstart-login >/dev/null || fail "login"
grep -q 'sso_account_id = 333333333333' <<< "$(section default)" || fail "the sandbox is the default"
grep -q 'sso_role_name = aws-dev-read-ps' <<< "$(section 'profile acme-dev-aws-dev-read-ps')" || fail "two roles in one account get a profile each"
grep -q 'sso_account_id = 222222222222' <<< "$(section 'profile acme-prod')" || fail "one role is named after its account"
grep -q 'region = eu-west-1' <<< "$(section 'profile mine')" || fail "a profile of your own is kept"
[ "$(git config user.email)" = 7+ana@users.noreply.github.com ] || fail "commits carry a name"
[ "$(stat -c %a "$HOME/.aws/config")" = 600 ] || fail "only you can read the config"

touch "$HOME/no-sandbox"
jumpstart-login >/dev/null || fail "a second login"
grep -q 'sso_account_id = 111111111111' <<< "$(section default)" || fail "without a sandbox, dev is the default"
[ "$(grep -c '^\[sso-session' "$HOME/.aws/config")" = 1 ] || fail "a second login replaces the first"
[ "$(grep -c '^\[profile mine\]' "$HOME/.aws/config")" = 1 ] || fail "a profile of your own is kept once"

# The doctor names what is missing, and only that.
echo "NAME=value" > .env.example
export NAME=value DB_HOST=127.0.0.1 DB_PORT=1
report="$(jumpstart-doctor)" && fail "the doctor missed the hooks and the database"
grep -q '^FIX   the Git hooks' <<< "$report" || fail "the doctor names the hooks"
grep -q '^FIX   the database' <<< "$report" || fail "the doctor names the database"
grep -q '^ok    signed in to AWS' <<< "$report" || fail "the doctor sees the AWS sign-in"
grep -q '^ok    every variable' <<< "$report" || fail "the doctor sees the variables"
echo "login and doctor passed"
