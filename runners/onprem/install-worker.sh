#!/usr/bin/env bash
# Adds this machine to the Orchard cluster as a runner worker.
#   Mac (Apple silicon): ./install-worker.sh <controller URL> <bootstrap token> [labels]
#   Linux (Vetu, less proven): same command, run with sudo
# Make the token on the controller: orchard get bootstrap-token <worker name>
# labels: comma-separated k=v that pools can target with worker_labels, e.g. size=large
set -euo pipefail

url=${1:?controller URL, e.g. https://orchard.example.com:6120}
token=${2:?bootstrap token}
labels=${3:-}
name=$(hostname -s)
label_args=()
[ -n "$labels" ] && label_args=(--labels "$labels")

case "$(uname -s)" in
Darwin)
  [ "$(uname -m)" = arm64 ] || { echo "Tart needs Apple silicon." >&2; exit 1; }
  command -v brew >/dev/null || { echo "Install Homebrew first: https://brew.sh" >&2; exit 1; }
  brew list tart >/dev/null 2>&1 || brew install cirruslabs/cli/tart
  brew list orchard >/dev/null 2>&1 || brew install openai/tools/orchard
  orchard_bin=$(command -v orchard)
  user=$(id -un)
  # The worker runs as root (for softnet isolation between VMs) and drops to
  # this user for Tart. macOS allows 2 macOS VMs per Mac at a time.
  plist=/Library/LaunchDaemons/dev.jumpstart.orchard-worker.plist
  args=""
  for a in "$orchard_bin" worker run "$url" --name "$name" --bootstrap-token "$token" --user "$user" "${label_args[@]}"; do
    args+="<string>$a</string>"
  done
  sudo tee "$plist" >/dev/null <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>dev.jumpstart.orchard-worker</string>
  <key>ProgramArguments</key><array>$args</array>
  <key>EnvironmentVariables</key><dict><key>PATH</key><string>/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin</string></dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>/var/log/jumpstart-orchard-worker.log</string>
  <key>StandardErrorPath</key><string>/var/log/jumpstart-orchard-worker.log</string>
</dict></plist>
PLIST
  sudo chmod 600 "$plist"
  sudo launchctl bootout system/dev.jumpstart.orchard-worker 2>/dev/null || true
  sudo launchctl bootstrap system "$plist"
  # Keep the Mac awake so jobs aren't paused.
  sudo pmset -a sleep 0 disksleep 0
  ;;
Linux)
  [ "$(id -u)" = 0 ] || { echo "Run with sudo on Linux." >&2; exit 1; }
  for b in orchard vetu; do
    command -v "$b" >/dev/null || { echo "Install $b first (https://github.com/cirruslabs/$b/releases), then re-run." >&2; exit 1; }
  done
  cat > /etc/systemd/system/jumpstart-orchard-worker.service <<UNIT
[Unit]
Description=Jumpstart Orchard worker
After=network-online.target
Wants=network-online.target

[Service]
ExecStart=$(command -v orchard) worker run $url --name $name --bootstrap-token $token ${label_args[*]}
Restart=always
RestartSec=10

[Install]
WantedBy=multi-user.target
UNIT
  chmod 600 /etc/systemd/system/jumpstart-orchard-worker.service
  systemctl daemon-reload
  systemctl enable --now jumpstart-orchard-worker
  ;;
*) echo "Workers run on macOS (Apple silicon) or Linux." >&2; exit 1 ;;
esac

echo "Worker $name joined $url. Check it with: orchard list workers"
