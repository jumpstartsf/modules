#!/usr/bin/env bash
# Cuts off a lost or compromised machine: gives the tunnel a new secret and
# drops every connection (docs/tunnels.md, Revocation). The tunnel's apps are
# down until you rerun install-connector.sh, with the new token, on the
# machines you still trust.
#   CLOUDFLARE_API_TOKEN=... CLOUDFLARE_ACCOUNT_ID=... ./rotate.sh <tunnel ID>
# The API token needs Account > Cloudflare Tunnel > Edit. The tunnel ID is in
# the stack's tunnel_token_steps output. Copy the new token from the dashboard;
# this script never prints it.
set -euo pipefail

tunnel=${1:?tunnel ID, from the stack output tunnel_token_steps}
: "${CLOUDFLARE_API_TOKEN:?set CLOUDFLARE_API_TOKEN}"
: "${CLOUDFLARE_ACCOUNT_ID:?set CLOUDFLARE_ACCOUNT_ID}"
[[ $tunnel =~ ^[0-9a-f-]{36}$ ]] || { echo "$tunnel isn't a tunnel ID" >&2; exit 2; }
api=https://api.cloudflare.com/client/v4/accounts/$CLOUDFLARE_ACCOUNT_ID/cfd_tunnel/$tunnel

call() { # method, then curl's data from stdin when there is any
  local method=$1; shift
  curl -fsS -X "$method" "$api$1" -H "Content-Type: application/json" \
    -H @<(printf 'Authorization: Bearer %s\n' "$CLOUDFLARE_API_TOKEN") "${@:2}" >/dev/null
}

read -rp "Rotate tunnel $tunnel and disconnect every replica now? [y/N] " yes
[ "$yes" = y ] || [ "$yes" = Y ] || { echo "Nothing changed."; exit 0; }

# The secret never goes in an argument or a log.
printf '{"tunnel_secret":"%s"}' "$(openssl rand -base64 32)" | call PATCH "" --data-binary @-
echo "New secret set: the old token can no longer connect."
call DELETE /connections
echo "Every replica is disconnected."
echo
echo "Next, on each machine you still trust: copy the new token from the dashboard"
echo "(the tunnel's Install connector page) and rerun ./install-connector.sh."
