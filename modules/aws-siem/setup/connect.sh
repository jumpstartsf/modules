#!/usr/bin/env bash
# Connects one system to the SIEM: stores its read-only credential, encrypted,
# in Parameter Store in the log account. Jumpstart's app gives you the command.
#
# Run it in AWS CloudShell, in the log account. All it needs there is
# ssm:PutParameter on /jumpstart/siem/*. Run it again to replace a credential.
# Nothing is printed or sent anywhere else. GitHub needs no credential here: your GitHub
# access app lets the SIEM in.
#
#   bash connect.sh cloudflare --account <log account> --region <region> --cloudflare-account <id>   (asks for the token)
#   bash connect.sh google --account … --region … --audience <provider> --service-account <email> --admin <email>
set -euo pipefail

die() { printf '\n\033[31m%s\033[0m\n' "$*" >&2; exit 1; }
system="${1:-}"; [ $# -gt 0 ] && shift
account="" region="" cf_account="" audience="" service_account="" admin=""
while [ $# -gt 0 ]; do
  [ $# -ge 2 ] || die "$1 needs a value."
  case "$1" in
    --account) account="$2" ;;
    --region) region="$2" ;;
    --cloudflare-account) cf_account="$2" ;;
    --audience) audience="$2" ;;
    --service-account) service_account="$2" ;;
    --admin) admin="$2" ;;
    *) die "Unknown argument: $1" ;;
  esac
  shift 2
done
[ -n "$account" ] && [ -n "$region" ] || die "--account and --region are needed. Copy the command from Jumpstart's app."

umask 077
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT

# It has to be the log account: the SIEM looks nowhere else.
here=$(aws sts get-caller-identity --query Account --output text)
[ "$here" = "$account" ] || die "This is account $here, but the SIEM runs in $account. Open CloudShell there and run this again."

# store <name> <file>: the file's JSON becomes an encrypted parameter. By file,
# so the value never shows in the list of running commands.
store() {
  jq -n --arg name "/jumpstart/siem/$1" --rawfile value "$2" '{Name: $name, Value: $value, Type: "SecureString", Overwrite: true}' > "$tmp/put.json"
  aws ssm put-parameter --region "$region" --cli-input-json "file://$tmp/put.json" > /dev/null
}

case "$system" in
  cloudflare)
    [ -n "$cf_account" ] || die "--cloudflare-account is needed."
    read -rsp "Paste the Cloudflare token (it won't show), then press Enter: " token; echo
    token=$(printf '%s' "$token" | tr -d '[:space:]')
    [ -n "$token" ] || die "No token."
    printf 'Authorization: Bearer %s' "$token" > "$tmp/header"
    since=$(date -u -d '1 hour ago' +%Y-%m-%dT%H:%M:%SZ) before=$(date -u +%Y-%m-%dT%H:%M:%SZ)
    curl -fsS -o /dev/null -H "@$tmp/header" "https://api.cloudflare.com/client/v4/accounts/$cf_account/logs/audit?since=$since&before=$before&limit=1" \
      || die "Cloudflare didn't let this token read the audit log. It needs Account Settings, Read, on account $cf_account. Nothing was stored."
    printf '%s' "$token" | jq -cR --arg account "$cf_account" '{token: ., account_id: $account}' > "$tmp/cloudflare.json"
    store cloudflare "$tmp/cloudflare.json"
    printf '\nStored, and the token can read the audit log.\n' ;;
  google)
    [ -n "$audience" ] && [ -n "$service_account" ] && [ -n "$admin" ] || die "--audience, --service-account and --admin are needed. The Google Cloud script prints this command."
    # No secret here: Google trusts the collector's AWS role.
    jq -cn --arg audience "$audience" --arg sa "$service_account" --arg admin "$admin" '{audience: $audience, service_account: $sa, admin: $admin}' > "$tmp/google.json"
    store google "$tmp/google.json"
    printf '\nStored.\n' ;;
  *) die "Say what to connect first: cloudflare or google." ;;
esac
echo
echo "The SIEM checks every 5 minutes. Its page in Jumpstart's app shows when $system connects."
