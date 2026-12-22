#!/usr/bin/env bash
# Connects one system to the SIEM: stores its read-only credential, encrypted,
# in Parameter Store in the log account. Jumpstart's app gives the command.
#
# Run in AWS CloudShell, in the log account, as an administrator. Run it again
# to replace a credential. Nothing is printed or sent anywhere else.
#
#   bash connect.sh github --account <log account> --region <region> --org <org> --code <code from GitHub>
#   bash connect.sh github --account … --region … --org <org> --app-id <id> --key-file <file.pem>   (a new key)
#   bash connect.sh cloudflare --account … --region … --cloudflare-account <id>   (asks for the token)
#   bash connect.sh google --account … --region … --audience <provider> --service-account <email> --admin <email>
set -euo pipefail

die() { printf '\n\033[31m%s\033[0m\n' "$*" >&2; exit 1; }
system="${1:-}"; [ $# -gt 0 ] && shift
account="" region="" org="" code="" app_id="" key_file="" cf_account="" audience="" service_account="" admin=""
while [ $# -gt 0 ]; do
  [ $# -ge 2 ] || die "$1 needs a value."
  case "$1" in
    --account) account="$2" ;;
    --region) region="$2" ;;
    --org) org="$2" ;;
    --code) code="$2" ;;
    --app-id) app_id="$2" ;;
    --key-file) key_file="$2" ;;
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

# The wrong account is the easy mistake: the SIEM would never see it there.
here=$(aws sts get-caller-identity --query Account --output text)
[ "$here" = "$account" ] || die "This is account $here, but the SIEM runs in $account. Open CloudShell there and run this again."

# store <name> <file>: the file's JSON becomes an encrypted parameter. By file,
# so the value never shows in the list of running commands.
store() {
  jq -n --arg name "/jumpstart/siem/$1" --rawfile value "$2" '{Name: $name, Value: $value, Type: "SecureString", Overwrite: true}' > "$tmp/put.json"
  aws ssm put-parameter --region "$region" --cli-input-json "file://$tmp/put.json" > /dev/null
}

case "$system" in
  github)
    [ -n "$org" ] || die "--org is needed."
    if [ -n "$code" ]; then
      [[ "$code" =~ ^[A-Za-z0-9_-]+$ ]] || die "That code doesn't look right. Copy the command from Jumpstart's app."
      # GitHub hands over the app's key once, for a code that works for one hour.
      curl -fsS -X POST -H "Accept: application/vnd.github+json" -o "$tmp/app.json" "https://api.github.com/app-manifests/$code/conversions" \
        || die "GitHub didn't accept the code. It works once, for an hour. Delete the app at https://github.com/organizations/$org/settings/apps and create it again from Jumpstart's app."
      owner=$(jq -r '.owner.login' "$tmp/app.json")
      [ "${owner,,}" = "${org,,}" ] || die "That app belongs to $owner, not $org. Nothing was stored."
      jq -c '{app_id: .id, private_key: .pem}' "$tmp/app.json" > "$tmp/github.json"
      jq -c '{secret: .webhook_secret}' "$tmp/app.json" > "$tmp/webhook.json"
      store github "$tmp/github.json"
      store github-webhook "$tmp/webhook.json"
      slug=$(jq -r '.slug' "$tmp/app.json")
      printf '\nStored. Last step: install the app on %s, for all repositories:\n\n  https://github.com/apps/%s/installations/new\n' "$org" "$slug"
    else
      [ -n "$app_id" ] && [ -f "$key_file" ] || die "Give --code, or --app-id with --key-file."
      jq -cn --argjson id "$app_id" --rawfile key "$key_file" '{app_id: $id, private_key: $key}' > "$tmp/github.json"
      store github "$tmp/github.json"
      printf '\nStored. Now delete the old key on the app'\''s page: https://github.com/organizations/%s/settings/apps\n' "$org"
    fi ;;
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
    # No secret here: Google trusts the collector's AWS role itself.
    jq -cn --arg audience "$audience" --arg sa "$service_account" --arg admin "$admin" '{audience: $audience, service_account: $sa, admin: $admin}' > "$tmp/google.json"
    store google "$tmp/google.json"
    printf '\nStored.\n' ;;
  *) die "Say what to connect first: github, cloudflare or google." ;;
esac
echo
echo "The SIEM checks every 5 minutes. Its page in Jumpstart's app shows when $system connects."
