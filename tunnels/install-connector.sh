#!/usr/bin/env bash
# Runs a Cloudflare Tunnel connector (cloudflared) on this machine as a
# service, so the apps the tunnel routes are reachable with no inbound ports
# (docs/tunnels.md). Run it on every machine that should be a replica of the
# tunnel, as an admin user (it uses sudo):
#   ./install-connector.sh [--ca <name>=<file>]...    install, or replace the token
#   ./install-connector.sh --upgrade                   update cloudflared, restart
# It asks for the tunnel's token (the stack's tunnel_token_steps output says
# where to copy it). The token never goes on a command line or in a log.
# --ca copies an origin's CA certificate to /etc/cloudflared/ca/<name>, the
# origin_ca a service names; the Orchard controller's is
#   --ca orchard.crt=$HOME/.orchard/controller/controller.crt
set -euo pipefail

etc=/etc/cloudflared
metrics=127.0.0.1:20241
label=com.cloudflare.cloudflared-jumpstart
unit=cloudflared-jumpstart
os=$(uname -s)
upgrade=false
cas=()
while [ $# -gt 0 ]; do
  case $1 in
    --upgrade) upgrade=true ;;
    --ca) cas+=("${2:?--ca needs <name>=<file>}"); shift ;;
    --ca=*) cas+=("${1#--ca=}") ;;
    *) echo "Unknown argument: $1" >&2; exit 2 ;;
  esac
  shift
done
[ "$(id -u)" -ne 0 ] || [ "$os" != Darwin ] || { echo "On a Mac, run this as your admin user, not root: Homebrew refuses root." >&2; exit 1; }

# ---- cloudflared, from Cloudflare's packages so it updates with the OS -----------
install_cloudflared() {
  if [ "$os" = Darwin ]; then
    command -v brew >/dev/null || { echo "Install Homebrew first: https://brew.sh" >&2; exit 1; }
    if brew list cloudflared >/dev/null 2>&1; then $upgrade && brew upgrade cloudflared || true; else brew install cloudflared; fi
  elif command -v apt-get >/dev/null; then
    if [ ! -f /etc/apt/sources.list.d/cloudflared.list ]; then
      sudo mkdir -p --mode=0755 /usr/share/keyrings
      curl -fsSL https://pkg.cloudflare.com/cloudflare-main.gpg | sudo tee /usr/share/keyrings/cloudflare-main.gpg >/dev/null
      echo 'deb [signed-by=/usr/share/keyrings/cloudflare-main.gpg] https://pkg.cloudflare.com/cloudflared any main' | sudo tee /etc/apt/sources.list.d/cloudflared.list >/dev/null
    fi
    sudo apt-get update -qq
    sudo apt-get install -y -qq cloudflared
  elif command -v dnf >/dev/null || command -v yum >/dev/null; then
    [ -f /etc/yum.repos.d/cloudflared.repo ] || curl -fsSL https://pkg.cloudflare.com/cloudflared.repo | sudo tee /etc/yum.repos.d/cloudflared.repo >/dev/null
    if command -v dnf >/dev/null; then sudo dnf install -y -q cloudflared; else sudo yum install -y -q cloudflared; fi
    $upgrade && { if command -v dnf >/dev/null; then sudo dnf upgrade -y -q cloudflared; else sudo yum update -y -q cloudflared; fi; }
  else
    echo "No apt, dnf or yum here. Install cloudflared from https://pkg.cloudflare.com/ and rerun." >&2; exit 1
  fi
  cloudflared_bin=$(command -v cloudflared)
  echo "cloudflared: $("$cloudflared_bin" --version | head -1)"
}

wait_ready() {
  echo "Waiting for the connector to reach Cloudflare..."
  for _ in $(seq 1 30); do
    if ready=$(curl -fsS "http://$metrics/ready" 2>/dev/null); then
      echo "Connected: $ready"
      return 0
    fi
    sleep 2
  done
  echo "Not connected after 60 seconds. Logs: $([ "$os" = Darwin ] && echo /Library/Logs/cloudflared.log || echo "journalctl -u $unit")" >&2
  echo "Check that outbound port 7844 (UDP and TCP) is open, and that the token is the tunnel's." >&2
  exit 1
}

restart() {
  if [ "$os" = Darwin ]; then
    sudo launchctl kickstart -k "system/$label"
  else
    sudo systemctl restart "$unit"
  fi
}

install_cloudflared
if $upgrade; then
  restart
  wait_ready
  exit 0
fi

# ---- Its own user: no shell, no home, no sudo ------------------------------------
if [ "$os" = Darwin ]; then
  user=_cloudflared
  if ! dscl . -read "/Users/$user" >/dev/null 2>&1; then
    # A hidden system account, like the ones macOS makes for its daemons.
    id=$(dscl . -list /Users UniqueID | awk '$2 >= 400 && $2 < 500 {print $2}' | sort -n | tail -1)
    id=$(( ${id:-400} + 1 ))
    sudo dscl . -create "/Groups/$user" PrimaryGroupID "$id"
    sudo dscl . -create "/Users/$user"
    sudo dscl . -create "/Users/$user" UniqueID "$id"
    sudo dscl . -create "/Users/$user" PrimaryGroupID "$id"
    sudo dscl . -create "/Users/$user" UserShell /usr/bin/false
    sudo dscl . -create "/Users/$user" NFSHomeDirectory /var/empty
    sudo dscl . -create "/Users/$user" RealName "Cloudflare Tunnel"
    sudo dscl . -create "/Users/$user" IsHidden 1
  fi
  group=$user
else
  user=cloudflared
  id "$user" >/dev/null 2>&1 || sudo useradd --system --no-create-home --shell "$(command -v nologin || echo /usr/sbin/nologin)" "$user"
  group=$user
fi

# ---- The token, read without echo, readable only by root and the service ---------
echo "Paste the tunnel's token (it won't show), then press Enter:"
IFS= read -rs token
echo
token=$(printf '%s' "$token" | tr -d '[:space:]')
# A token is base64 JSON {a: account, t: tunnel, s: secret}; show only the tunnel.
tunnel_id=$(printf '%s' "$token" | base64 -d 2>/dev/null | sed -n 's/.*"t":"\([^"]*\)".*/\1/p' || true)
[ -n "$tunnel_id" ] || { echo "That isn't a tunnel token. Copy the long value after --token (or 'service install') on the tunnel's Install connector page." >&2; exit 1; }
sudo install -d -m 0750 -o root -g "$group" "$etc"
printf '%s' "$token" | sudo tee "$etc/token.new" >/dev/null
unset token
sudo chown "root:$group" "$etc/token.new"
sudo chmod 0640 "$etc/token.new"
sudo mv "$etc/token.new" "$etc/token"
echo "Token stored in $etc/token for tunnel $tunnel_id."

# ---- Origin CA certificates (origin_ca in a tunnel service) ----------------------
for pair in "${cas[@]+"${cas[@]}"}"; do
  name=${pair%%=*} file=${pair#*=}
  [[ $name =~ ^[A-Za-z0-9._-]+$ ]] || { echo "--ca name $name must be a file name" >&2; exit 1; }
  [ -f "$file" ] || { echo "--ca $name: no file $file" >&2; exit 1; }
  sudo install -d -m 0755 -o root -g "$group" "$etc/ca"
  sudo install -m 0644 -o root -g "$group" "$file" "$etc/ca/$name"
  echo "Origin CA $name installed."
done

# ---- The service: restarts on failure and at boot, metrics on localhost only -----
if [ "$os" = Darwin ]; then
  plist=/Library/LaunchDaemons/$label.plist
  sudo touch /Library/Logs/cloudflared.log
  sudo chown "$user:$group" /Library/Logs/cloudflared.log
  sudo tee "$plist" >/dev/null <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$label</string>
  <key>ProgramArguments</key><array>
    <string>$cloudflared_bin</string><string>--no-autoupdate</string>
    <string>tunnel</string><string>--metrics</string><string>$metrics</string>
    <string>run</string><string>--token-file</string><string>$etc/token</string>
  </array>
  <key>UserName</key><string>$user</string>
  <key>GroupName</key><string>$group</string>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>5</integer>
  <key>StandardOutPath</key><string>/Library/Logs/cloudflared.log</string>
  <key>StandardErrorPath</key><string>/Library/Logs/cloudflared.log</string>
</dict></plist>
PLIST
  sudo chown root:wheel "$plist"
  sudo chmod 0644 "$plist"
  sudo launchctl bootout "system/$label" 2>/dev/null || true
  sudo launchctl bootstrap system "$plist"
else
  sudo tee "/etc/systemd/system/$unit.service" >/dev/null <<UNIT
[Unit]
Description=Cloudflare Tunnel connector (Jumpstart)
After=network-online.target
Wants=network-online.target

[Service]
User=$user
Group=$group
ExecStart=$cloudflared_bin --no-autoupdate tunnel --metrics $metrics run --token-file $etc/token
Restart=on-failure
RestartSec=5
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
PrivateDevices=yes
CapabilityBoundingSet=
ReadOnlyPaths=$etc

[Install]
WantedBy=multi-user.target
UNIT
  sudo systemctl daemon-reload
  sudo systemctl enable "$unit" >/dev/null
  sudo systemctl restart "$unit"
fi

wait_ready
echo "This machine is a replica of tunnel $tunnel_id. Once every replica is up,"
echo "set the tunnel's connected: true in infra/jumpstart.yaml to turn on its health alert."
