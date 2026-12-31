#!/usr/bin/env bash
# Sets up the Orchard controller and Jumpstart's runner bridge on one always-on
# Mac (runners/onprem/README.md). Run it as the admin user that will own them:
#   ./install-controller.sh <controller hostname> <bridge config .json>
# The first run makes this Mac's key and prints its certificate, for
# ci.runners.onprem.controller_certificate in jumpstart.yaml. Once that is applied, save
# the config with `terraform output -json onprem_bridge` in infra/foundation/ci-runners,
# and run it again.
#
# A setup from before certificates passes its GitHub App's key (.pem) as a third argument.
set -euo pipefail

host=${1:?controller hostname, e.g. orchard.example.com}
config=${2:-}
key=${3:-}
home=$HOME/.jumpstart-runners
here=$(cd "$(dirname "$0")" && pwd)

mkdir -p "$home"
chmod 700 "$home"
# How this Mac signs in: the same file, by checksum, as in the Docker controller.
read -r sum url < <(sed -n 's/^ADD --checksum=sha256:\([0-9a-f]*\) \(https:[^ ]*\) .*/\1 \2/p' "$here/../docker/controller.Dockerfile")
curl -fsSLo "$home/machine.py.new" "$url"
echo "$sum  $home/machine.py.new" | shasum -a 256 -c - >/dev/null || { echo "$url isn't the file this script expects." >&2; exit 1; }
mv "$home/machine.py.new" "$home/machine.py"
python3 "$home/machine.py" helper >/dev/null
if [ -z "$key" ]; then
  certificate=$(python3 "$home/machine.py" new "$home" orchard)
  if [ -z "$config" ] || ! grep -q '"access": *"' "$config"; then
    echo "In infra/jumpstart.yaml, under ci.runners.onprem, set:"
    echo "  controller_certificate: $certificate"
    echo "Merge it, save the bridge's config again, and run this again with it."
    exit
  fi
fi

command -v brew >/dev/null || { echo "Install Homebrew first: https://brew.sh" >&2; exit 1; }
brew list orchard >/dev/null 2>&1 || brew install openai/tools/orchard
orchard_bin=$(command -v orchard)

mkdir -p "$HOME/Library/LaunchAgents"
install -m 600 "$config" "$home/config.json"
[ -z "$key" ] || install -m 600 "$key" "$home/app.pem"
install -m 755 "$here/bridge.py" "$home/"

# The admin token is created once and kept in the login keychain.
if ! admin=$(security find-generic-password -s jumpstart-orchard-admin -w 2>/dev/null); then
  admin=$(openssl rand -hex 24)
  security add-generic-password -s jumpstart-orchard-admin -a bootstrap-admin -w "$admin"
fi

plist() { # label, program args..., env pairs come from $env_xml
  local label=$1; shift
  local args=""
  for a in "$@"; do args+="<string>$a</string>"; done
  cat > "$HOME/Library/LaunchAgents/$label.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$label</string>
  <key>ProgramArguments</key><array>$args</array>
  <key>EnvironmentVariables</key><dict>$env_xml</dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>$home/$label.log</string>
  <key>StandardErrorPath</key><string>$home/$label.log</string>
</dict></plist>
PLIST
  chmod 600 "$HOME/Library/LaunchAgents/$label.plist"
  launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
  launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/$label.plist"
}

env_xml="<key>ORCHARD_BOOTSTRAP_ADMIN_TOKEN</key><string>$admin</string>"
plist dev.jumpstart.orchard-controller "$orchard_bin" controller run
sleep 5
cert=$HOME/.orchard/controller/controller.crt
[ -f "$cert" ] || { echo "Controller didn't start; see $home/dev.jumpstart.orchard-controller.log" >&2; exit 1; }

url=https://$host:6120
orchard context create --name jumpstart --force \
  --service-account-name bootstrap-admin --service-account-token "$admin" "$url"
orchard context default jumpstart

# The bridge gets only compute rights, never admin.
if ! bridge=$(security find-generic-password -s jumpstart-orchard-bridge -w 2>/dev/null); then
  bridge=$(openssl rand -hex 24)
  security add-generic-password -s jumpstart-orchard-bridge -a jumpstart-bridge -w "$bridge"
fi
orchard delete service-account jumpstart-bridge >/dev/null 2>&1 || true
orchard create service-account jumpstart-bridge --token "$bridge" --roles compute:read --roles compute:write

env_xml="<key>ORCHARD_SERVICE_ACCOUNT_NAME</key><string>jumpstart-bridge</string>
<key>ORCHARD_SERVICE_ACCOUNT_TOKEN</key><string>$bridge</string>
<key>ORCHARD_CA_FILE</key><string>$cert</string>
<key>GITHUB_APP_KEY_FILE</key><string>$home/app.pem</string>
<key>PATH</key><string>/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin</string>"
python3 "$home/bridge.py" --config "$home/config.json" --once || echo "First bridge pass failed: add workers, then check $home/dev.jumpstart.runner-bridge.log" >&2
plist dev.jumpstart.runner-bridge /usr/bin/python3 "$home/bridge.py" --config "$home/config.json"

echo
echo "Controller: $url (certificate: $cert)"
# For the Cloudflare tunnel's config, if you use one.
cert_name=$(openssl x509 -in "$cert" -noout -ext subjectAltName 2>/dev/null | sed -n 's/.*DNS:\([^,]*\).*/\1/p' | head -1)
[ -n "$cert_name" ] || cert_name=$(openssl x509 -in "$cert" -noout -subject -nameopt multiline | sed -n 's/^ *commonName *= *//p')
echo "Certificate name (the tunnel's originServerName): $cert_name"
echo "Add each machine as a worker. Make a token here with:"
echo "  orchard get bootstrap-token <worker name>"
echo "then on the machine run install-worker.sh $url <token> (copy $cert to it too)."
