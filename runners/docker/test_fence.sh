#!/usr/bin/env bash
# Checks on real Docker that a job reaches the internet and nothing on the machine's own network.
# Needs Linux and root:
#   sudo runners/docker/test_fence.sh <controller image>
set -euo pipefail
image=$1

# A stand-in for another device on the network: a server at 10.99.0.2, beyond this machine.
cleanup() {
  kill "${web:-}" "${device:-}" 2>/dev/null || true
  ip netns del fence-lan 2>/dev/null || true
}
trap cleanup EXIT
cleanup
ip netns add fence-lan
ip link add fence-lan type veth peer name eth0 netns fence-lan
ip addr add 10.99.0.1/24 dev fence-lan
ip link set fence-lan up
ip netns exec fence-lan ip addr add 10.99.0.2/24 dev eth0
ip netns exec fence-lan ip link set eth0 up
ip netns exec fence-lan ip route add default via 10.99.0.1
# Not python3 -m http.server: it looks up its own name first, which takes long without DNS.
serve='import http.server as h, socketserver as s; s.TCPServer.allow_reuse_address = True; s.TCPServer(("", 8099), h.BaseHTTPRequestHandler).serve_forever()'
ip netns exec fence-lan python3 -c "$serve" >/dev/null 2>&1 &
device=$!
python3 -c "$serve" >/dev/null 2>&1 &
web=$!
for server in 10.99.0.2 127.0.0.1; do curl -s -o /dev/null --retry 10 --retry-connrefused --retry-delay 1 "http://$server:8099"; done

prepare() { # what the controller does before it starts jobs, without building the job image
  docker run --rm -v /var/run/docker.sock:/var/run/docker.sock --entrypoint python3 "$image" -c "
import sys; sys.path.insert(0, '/app')
import bridge
bridge.Docker.IMAGE = '$image'
bridge.IMAGE_AGE = float('inf')
bridge.Docker('/app/runner', 'test', local_network=$1).prepare()"
}
failed=0
check() { # <reaches|blocked> <address> <what it is>
  local got=reaches out
  out=$(docker run --rm --network jumpstart-runners --cap-drop ALL --entrypoint curl "$image" \
    -sS -o /dev/null --connect-timeout 5 --max-time 15 "$2" 2>&1) || got=blocked
  [ "$got" = "$1" ] && echo "ok: $1: $3" || { echo "FAILED: $3 should be $1. ${out%%$'\n'*}"; failed=1; }
}

prepare True
gateway=$(docker network inspect -f '{{(index .IPAM.Config 0).Gateway}}' jumpstart-runners)
own=$(hostname -I | cut -d' ' -f1)
check reaches http://10.99.0.2:8099 "another device, with --local-network"
check reaches "http://$gateway:8099" "this machine, with --local-network"

prepare False
prepare False   # again, as every hour
check blocked http://10.99.0.2:8099 "another device"
check blocked "http://$gateway:8099" "this machine by its Docker address"
check blocked "http://$own:8099" "this machine by its own address"
check blocked http://169.254.169.254 "a cloud's address for the machine's credentials"
check reaches "${INTERNET:-https://github.com}" "the internet, by name"
exit $failed
