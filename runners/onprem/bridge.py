#!/usr/bin/env python3
"""Jumpstart's on-prem runner bridge: GitHub Actions runners in Orchard VMs.

Keeps each pool of ci.runners.onprem.pools (jumpstart.yaml) topped up with
`idle` booted, registered runners, never more than `max` VMs. Every VM is
fresh, takes exactly one job (a just-in-time runner config, single use), and
is deleted once GitHub has removed its runner after the job. Orchard places
the VMs on its workers: Tart on Macs, Vetu on Linux boxes.

No webhooks and no inbound port: the bridge polls Orchard and GitHub every
POLL seconds, so it can sit on the LAN next to the Orchard controller.

  python3 bridge.py --config jumpstart-runners.json         # run forever
  python3 bridge.py --config jumpstart-runners.json --once  # one pass, then exit

Settings come from the ci-runners stack (terraform output -json
onprem_bridge). Secrets come from the environment, never the config:
  ORCHARD_SERVICE_ACCOUNT_NAME, ORCHARD_SERVICE_ACCOUNT_TOKEN
      an Orchard service account with compute:read and compute:write
  ORCHARD_CA_FILE   the controller's certificate (controller.crt in its data dir)
  GITHUB_APP_KEY_FILE   the runner GitHub App's private key (.pem)
Standard library only, plus the openssl command to sign the app's JWT.
"""

import argparse
import base64
import json
import os
import secrets
import ssl
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timezone

PREFIX = "jumpstart-"
POLL = 15                 # seconds between passes
BOOT_GRACE = 600          # seconds a VM may take to boot and come online
MAX_AGE = 6 * 3600        # a VM older than this is removed, job or not
RUNNER_VERSION = "2.339.1"
GITHUB_API = "https://api.github.com"


def log(msg):
    print(f"{datetime.now(timezone.utc).isoformat(timespec='seconds')} {msg}", flush=True)


def b64url(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


class GitHub:
    """Org runners through the client's own runner GitHub App."""

    def __init__(self, org, app_id, installation_id, key_file):
        self.org, self.app_id, self.installation_id, self.key_file = org, str(app_id), str(installation_id), key_file
        self._token, self._expires = None, 0

    def _jwt(self):
        now = int(time.time())
        head = b64url(json.dumps({"alg": "RS256", "typ": "JWT"}).encode())
        body = b64url(json.dumps({"iat": now - 60, "exp": now + 540, "iss": self.app_id}).encode())
        signed = f"{head}.{body}".encode()
        sig = subprocess.run(["openssl", "dgst", "-sha256", "-sign", self.key_file],
                             input=signed, capture_output=True, check=True).stdout
        return f"{head}.{body}.{b64url(sig)}"

    def _call(self, method, path, body=None, token=None):
        req = urllib.request.Request(GITHUB_API + path, method=method,
                                     data=None if body is None else json.dumps(body).encode())
        req.add_header("Accept", "application/vnd.github+json")
        req.add_header("X-GitHub-Api-Version", "2022-11-28")
        req.add_header("Authorization", f"Bearer {token or self.token()}")
        with urllib.request.urlopen(req, timeout=30) as r:
            raw = r.read()
            return json.loads(raw) if raw else None

    def token(self):
        if not self._token or time.time() > self._expires - 300:
            out = self._call("POST", f"/app/installations/{self.installation_id}/access_tokens", token=self._jwt())
            self._token = out["token"]
            self._expires = datetime.fromisoformat(out["expires_at"].replace("Z", "+00:00")).timestamp()
        return self._token

    def runners(self):
        """Every self-hosted runner of the org whose name Jumpstart gave it, by name."""
        found, page = {}, 1
        while True:
            out = self._call("GET", f"/orgs/{self.org}/actions/runners?per_page=100&page={page}")
            for r in out.get("runners", []):
                if r["name"].startswith(PREFIX):
                    found[r["name"]] = r
            if len(out.get("runners", [])) < 100:
                return found
            page += 1

    def jit_config(self, name, label):
        out = self._call("POST", f"/orgs/{self.org}/actions/runners/generate-jitconfig", {
            "name": name, "runner_group_id": 1, "labels": [label], "work_folder": "_work",
        })
        return out["encoded_jit_config"]

    def delete_runner(self, runner_id):
        self._call("DELETE", f"/orgs/{self.org}/actions/runners/{runner_id}")


class Orchard:
    """The Orchard controller's REST API (/v1)."""

    def __init__(self, url, name, token, ca_file):
        self.url = url.rstrip("/")
        self.auth = "Basic " + base64.b64encode(f"{name}:{token}".encode()).decode()
        self.ctx = ssl.create_default_context(cafile=ca_file) if ca_file else ssl.create_default_context()
        if ca_file:
            # Orchard's own certificate names the controller, not this host name.
            self.ctx.check_hostname = False

    def _call(self, method, path, body=None):
        req = urllib.request.Request(self.url + "/v1" + path, method=method,
                                     data=None if body is None else json.dumps(body).encode())
        req.add_header("Authorization", self.auth)
        req.add_header("Content-Type", "application/json")
        with urllib.request.urlopen(req, timeout=30, context=self.ctx) as r:
            raw = r.read()
            return json.loads(raw) if raw else None

    def vms(self):
        return [vm for vm in (self._call("GET", "/vms") or []) if vm.get("name", "").startswith(PREFIX)]

    def create_vm(self, spec):
        return self._call("POST", "/vms", spec)

    def delete_vm(self, name):
        try:
            self._call("DELETE", "/vms/" + urllib.parse.quote(name))
        except urllib.error.HTTPError as e:
            if e.code != 404:
                raise


def startup_script(os_name):
    """Runs inside the VM: install the pinned runner if the image lacks it, take one job."""
    platform = "osx-arm64" if os_name == "macos" else "linux-arm64"
    return f"""set -eu
dir="$HOME/actions-runner"
if [ ! -x "$dir/run.sh" ]; then
  v={RUNNER_VERSION}
  tgz="actions-runner-{platform}-$v.tar.gz"
  # The release notes carry each tarball's SHA-256 between markers.
  want=$(curl -fsSL "https://api.github.com/repos/actions/runner/releases/tags/v$v" \\
    | python3 -c 'import json,re,sys; b=json.load(sys.stdin)["body"]; print(re.search(r"BEGIN SHA {platform} -->([0-9a-f]{{64}})", b).group(1))')
  curl -fsSLo "/tmp/$tgz" "https://github.com/actions/runner/releases/download/v$v/$tgz"
  got=$( (shasum -a 256 "/tmp/$tgz" 2>/dev/null || sha256sum "/tmp/$tgz") | cut -d' ' -f1)
  [ "$got" = "$want" ] || {{ echo "runner tarball checksum mismatch" >&2; exit 1; }}
  mkdir -p "$dir" && tar -xzf "/tmp/$tgz" -C "$dir" && rm -f "/tmp/$tgz"
fi
cd "$dir"
exec ./run.sh --jitconfig "$JUMPSTART_JIT_CONFIG"
"""


def vm_spec(name, pool, jit):
    macos = pool["os"] == "macos"
    return {
        "name": name,
        "image": pool["image"],
        "cpu": int(pool["cpu"]),
        "memory": int(pool["memory_mb"]),
        "diskSize": int(pool["disk_gb"]),
        "os": "darwin" if macos else "linux",
        "arch": "arm64",
        "runtime": pool.get("runtime") or ("tart" if macos else "vetu"),
        "headless": True,
        "restart_policy": "Never",
        "labels": pool.get("worker_labels") or {},
        "startup_script": {"script_content": startup_script(pool["os"]), "env": {"JUMPSTART_JIT_CONFIG": jit}},
    }


def age(vm, now):
    created = vm.get("createdAt") or ""
    try:
        return now - datetime.fromisoformat(created.replace("Z", "+00:00")).timestamp()
    except ValueError:
        return 0


def pool_of(name, pools):
    # jumpstart-<pool>-<8 hex>
    rest = name[len(PREFIX):]
    pool = rest.rsplit("-", 1)[0]
    return pool if pool in pools else None


def reconcile(cfg, orchard, github, now=None, rand=secrets.token_hex):
    """One pass: remove finished or stuck VMs and runners, then top up each pool."""
    now = time.time() if now is None else now
    pools = cfg["pools"]
    vms = orchard.vms()
    runners = github.runners()
    vm_names = {vm["name"] for vm in vms}
    live = []
    for vm in vms:
        name, runner, a = vm["name"], runners.get(vm["name"]), age(vm, now)
        reason = None
        if pool_of(name, pools) is None:
            reason = "its pool is no longer configured"
        elif vm.get("status") == "failed":
            reason = f"Orchard reports it failed: {vm.get('status_message', '')}"
        elif a > MAX_AGE:
            reason = "it is older than the maximum job time"
        elif runner is None and a > BOOT_GRACE:
            reason = "its runner finished its job"
        elif runner is not None and runner.get("status") != "online" and a > BOOT_GRACE:
            reason = "its runner never came online"
        if reason:
            log(f"delete {name}: {reason}")
            orchard.delete_vm(name)
            if runner is not None:
                github.delete_runner(runner["id"])
            continue
        live.append(vm)
    # A registered runner whose VM is gone will never run a job.
    for name, runner in runners.items():
        if name not in vm_names and runner.get("status") != "online":
            log(f"delete runner {name}: no VM")
            github.delete_runner(runner["id"])
    created = []
    for pool_name, pool in sorted(pools.items()):
        mine = [vm for vm in live if pool_of(vm["name"], pools) == pool_name]
        idle = [vm for vm in mine if not runners.get(vm["name"], {}).get("busy", False)]
        want = min(int(pool["idle"]) - len(idle), int(pool["max"]) - len(mine))
        for _ in range(max(want, 0)):
            name = f"{PREFIX}{pool_name}-{rand(4)}"
            jit = github.jit_config(name, pool["label"])
            orchard.create_vm(vm_spec(name, pool, jit))
            log(f"create {name} in pool {pool_name}")
            created.append(name)
    return created


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--config", required=True, help="terraform output -json onprem_bridge, saved to a file")
    ap.add_argument("--once", action="store_true", help="one pass, then exit")
    args = ap.parse_args(argv)
    with open(args.config) as f:
        cfg = json.load(f)
    if not cfg or not cfg.get("pools"):
        sys.exit("No on-prem pools in the config: set ci.runners.onprem in jumpstart.yaml.")
    env = os.environ
    orchard = Orchard(cfg["orchard_url"], env["ORCHARD_SERVICE_ACCOUNT_NAME"],
                      env["ORCHARD_SERVICE_ACCOUNT_TOKEN"], env.get("ORCHARD_CA_FILE"))
    github = GitHub(cfg["github_org"], cfg["github_app_id"], cfg["github_app_installation_id"],
                    env["GITHUB_APP_KEY_FILE"])
    while True:
        try:
            reconcile(cfg, orchard, github)
        except (urllib.error.URLError, OSError, KeyError, ValueError, subprocess.CalledProcessError) as e:
            log(f"pass failed, retrying: {e}")
            if args.once:
                return 1
        if args.once:
            return 0
        time.sleep(POLL)


if __name__ == "__main__":
    sys.exit(main())
