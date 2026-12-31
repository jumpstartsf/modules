#!/usr/bin/env python3
"""Jumpstart's on-prem runner bridge: GitHub Actions runners on your machines.

Keeps each pool of ci.runners.onprem.pools (jumpstart.yaml) topped up with
`idle` booted, registered runners, never more than `max`. Every runner is a
fresh VM or container, takes exactly one job (a just-in-time runner config,
single use), and is deleted after the job.

Where they run is --host:
  orchard  VMs that Orchard places on its workers: Tart on Macs, Vetu on
           Linux boxes (README.md). Serves the tart and vetu pools.
  docker   containers on the machine the bridge is on, any that has Docker
           (../docker/README.md). Serves the docker pools. Several machines
           can serve one pool: each runs its own bridge.

No webhooks and no inbound port: the bridge only polls.

  python3 bridge.py --config jumpstart-runners.json         # run forever
  python3 bridge.py --config jumpstart-runners.json --once  # one pass, then exit

Orchard's settings come from the ci-runners stack (terraform output -json
onprem_bridge). A Docker machine gets its own as flags: modules/config writes
its whole command from ci.runners.onprem.machines.

Its runners come from your GitHub access app (docs/github-access.md). The machine
signs in to that with a key of its own, which can do nothing else. machine.py makes
the key here. It is the app's own program (github-access-app's clients/machine.py),
and controller.Dockerfile and install-controller.sh put it next to this file. Settings from before that name a runner GitHub App instead, and
GITHUB_APP_KEY_FILE is that app's private key (.pem).

Orchard's secrets come from the environment, never the settings:
  ORCHARD_SERVICE_ACCOUNT_NAME, ORCHARD_SERVICE_ACCOUNT_TOKEN
      an Orchard service account with compute:read and compute:write
  ORCHARD_CA_FILE   the controller's certificate (controller.crt in its data dir)
Standard library only, plus the openssl command to sign in with the key.
"""

import argparse
import base64
import hashlib
import json
import os
import re
import secrets
import signal
import socket
import ssl
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timezone

PREFIX = "jumpstart-"
POLL = {"orchard": 15, "docker": 5}   # seconds between passes
BOOT_GRACE = 600          # seconds a VM may take to boot and come online
RETRY_WAIT = 60           # seconds before a container that failed is replaced
MAX_AGE = 6 * 3600        # an idle runner older than this is replaced; a busy one gets as long again
IMAGE_AGE = 14 * 86400    # the job image is rebuilt this often, for a current runner and packages
RUNNER_VERSION = "2.339.1"
GITHUB_API = "https://api.github.com"
MACHINE = re.compile(r"[a-z][a-z0-9-]{0,19}")
POOL = re.compile(r"[a-z][a-z0-9-]{1,19}")
# What a job used, from the paths it made. Only names come from there, never a file.
USED = re.compile(r"""/(?:
    registry\.terraform\.io/(?P<provider>[a-z0-9-]{1,64}/[a-z0-9-]{1,64}/\d+\.\d+\.\d+)/linux_(?:amd64|arm64)
  | _work/_actions/(?P<action>[A-Za-z0-9-]{1,39}/[A-Za-z0-9_][A-Za-z0-9_.-]{0,99}/[0-9a-f]{40})
  | _work/_tool/node/(?P<node>\d+\.\d+\.\d+)/[a-z0-9]+\.complete
  | _work/\.jumpstart/terraform-(?P<terraform>\d+\.\d+\.\d+)
)$""", re.M | re.X)
KEPT_MAX = {"provider": 40, "action": 60, "node": 5, "terraform": 5}   # of each, the last used in a day
# Where jobs can't go: private networks, Tailscale's and other shared addresses, the machine
# itself, and link-local, where clouds keep a machine's own credentials.
LOCAL = ("0.0.0.0/8", "10.0.0.0/8", "100.64.0.0/10", "127.0.0.0/8", "169.254.0.0/16", "172.16.0.0/12", "192.168.0.0/16",
         "224.0.0.0/3")
KEEPER = os.path.join(os.path.dirname(os.path.abspath(__file__)), "cache.py")
# Links Node to where setup-node looks first. After 30 days a job downloads it
# again, so a workflow that asks for "22" doesn't stay on an old release.
START = """mkdir -p _work/_tool/node
find {cache}/node -mindepth 1 -maxdepth 1 -mtime -30 -exec ln -s -t _work/_tool/node {{}} + 2> /dev/null
exec ./run.sh"""


def log(msg):
    print(f"{datetime.now(timezone.utc).isoformat(timespec='seconds')} {msg}", flush=True)


def b64url(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def github_call(method, path, token, body=None):
    req = urllib.request.Request(GITHUB_API + path, method=method,
                                 data=None if body is None else json.dumps(body).encode())
    req.add_header("Accept", "application/vnd.github+json")
    req.add_header("X-GitHub-Api-Version", "2022-11-28")
    req.add_header("Authorization", f"Bearer {token}")
    with urllib.request.urlopen(req, timeout=30) as r:
        raw = r.read()
        return json.loads(raw) if raw else None


class RunnerApp:
    """Tokens from a GitHub App that only has runners, as setups from before the GitHub access app use."""

    def __init__(self, app_id, installation_id, key_file):
        self.app_id, self.installation_id, self.key_file = str(app_id), str(installation_id), key_file

    def _jwt(self):
        now = int(time.time())
        head = b64url(json.dumps({"alg": "RS256", "typ": "JWT"}).encode())
        body = b64url(json.dumps({"iat": now - 60, "exp": now + 540, "iss": self.app_id}).encode())
        signed = f"{head}.{body}".encode()
        sig = subprocess.run(["openssl", "dgst", "-sha256", "-sign", self.key_file],
                             input=signed, capture_output=True, check=True).stdout
        return f"{head}.{body}.{b64url(sig)}"

    def token(self):
        return github_call("POST", f"/app/installations/{self.installation_id}/access_tokens", self._jwt())


def signed_in_machine(folder, line):
    """This machine's sign-in to the GitHub access app. line is what --access takes."""
    import machine   # only here, as setups with a RunnerApp don't need it
    return machine.Machine(folder, line)


class GitHub:
    """The org's runners. source gives the tokens: this machine's sign-in, or a RunnerApp.

    A machine with the access app's add_runner gets no token that changes anything:
    the app adds and removes its runners. Its line names it, in <function>:machine-<name>."""

    def __init__(self, org, source):
        self.org, self.source = org, source
        self._token, self._expires = None, 0
        self.asks = getattr(source, "alias", "").startswith("machine-")

    def _call(self, method, path, body=None):
        return github_call(method, path, self.token(), body)

    def token(self):
        if not self._token or time.time() > self._expires - 300:
            out = self.source.token()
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
        if self.asks:
            return self.source.call({"name": name, "label": label})["config"]
        out = self._call("POST", f"/orgs/{self.org}/actions/runners/generate-jitconfig", {
            "name": name, "runner_group_id": 1, "labels": [label], "work_folder": "_work",
        })
        return out["encoded_jit_config"]

    def delete_runner(self, runner_id):
        """False if GitHub refuses because the runner is on a job."""
        if self.asks:
            return self.source.call({"remove": runner_id})["removed"]
        try:
            self._call("DELETE", f"/orgs/{self.org}/actions/runners/{runner_id}")
        except urllib.error.HTTPError as e:
            if e.code == 422:
                return False
            if e.code != 404:
                raise
        return True


class Orchard:
    """The Orchard controller's REST API (/v1)."""

    machine = None   # one bridge serves the whole cluster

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

    def create(self, name, pool, jit):
        return self._call("POST", "/vms", vm_spec(name, pool, jit))

    def delete_vm(self, name):
        try:
            self._call("DELETE", "/vms/" + urllib.parse.quote(name))
        except urllib.error.HTTPError as e:
            if e.code != 404:
                raise


class Docker:
    """This machine's Docker Engine, through the docker command.

    A job's container gets no Docker socket, no folder of the machine, no
    root and no capabilities. Containers can't reach each other. What they
    share is a volume of public tools (../docker/cache.py), which they can only read.
    They reach the internet, and nothing on the machine's own network (fence).
    """

    LABEL = "dev.jumpstart.runner"
    IMAGE = "jumpstart-runner"
    NETWORK = "jumpstart-runners"
    VOLUME = "jumpstart-cache"
    CACHE = "/opt/jumpstart-cache"

    def __init__(self, image_dir, machine=None, run=subprocess.run, keeper=KEEPER, local_network=False):
        self.image_dir, self.machine, self._run, self.keeper = image_dir, machine, run, keeper
        self.local_network, self._next_fence = local_network, 0
        self._next_build = 0
        self._used, self._kept, self._next_keep, self._retry_keep = {}, set(), 0, 0   # what jobs share

    def _docker(self, *args, env=None, timeout=120, asks=None):
        r = self._run(["docker", *args], capture_output=True, text=True, timeout=timeout, input=asks,
                      env=None if env is None else {**os.environ, **env})
        if r.returncode:
            raise OSError(f"docker {args[0]} {args[1] if len(args) > 1 else ''}: {r.stderr.strip()[-500:]}")
        return r.stdout

    def prepare(self, now=None):
        """This machine's name, the job network, and a job image no older than IMAGE_AGE."""
        now = time.time() if now is None else now
        if not self.machine:
            # With no name in the config, this Docker Engine's own ID.
            engine = self._docker("info", "--format", "{{.ID}}").strip()
            if not engine:
                raise OSError("docker info gave no engine ID")
            self.machine = hashlib.sha256(engine.encode()).hexdigest()[:6]
        if now >= self._next_fence:
            if self.NETWORK not in self._docker("network", "ls", "--format", "{{.Name}}").split():
                self._docker("network", "create", "--label", self.LABEL,
                             "-o", "com.docker.network.bridge.enable_icc=false", self.NETWORK)
            self.fence()
            self._next_fence = now + 3600
        if now < self._next_build:
            return
        built = None
        if self._docker("images", "-q", self.IMAGE).strip():
            built = age_of(self._docker("image", "inspect", "-f", "{{.Created}}", self.IMAGE).strip(), now)
        if built is not None and built < IMAGE_AGE:
            self._next_build = now + 3600
            return
        log("build the job image" if built is None else "rebuild the job image: it is two weeks old")
        try:
            self._docker("build", "--pull", "--no-cache", "-t", self.IMAGE, self.image_dir, timeout=1800)
            self._docker("image", "prune", "-f", "--filter", f"label={self.LABEL}")  # its older builds only
        except (OSError, subprocess.TimeoutExpired) as e:
            if built is None:
                raise
            log(f"keeping the old job image, trying again tomorrow: {e}")
            self._next_build = now + 86400

    def fence(self):
        """Keeps jobs off the machine's own network. Without it no job starts: this raises.

        The rules belong in the network of Docker's host, which on Windows and Macs is Docker
        Desktop's virtual machine. So a container of this program's own image sets them there."""
        image = self._docker("inspect", "-f", "{{.Image}}", socket.gethostname()).strip()
        helper = ("run", "--rm", "-i", "--cap-drop", "ALL", "--security-opt", "no-new-privileges")
        nft = (*helper, "--network", "host", "--cap-add", "NET_ADMIN", "--entrypoint", "nft", image, "-f", "-")
        if self.local_network:
            try:
                self._docker(*nft, asks="table inet jumpstart-runners\ndelete table inet jumpstart-runners\n")
            except OSError:
                pass   # a machine that can't have the rules has none to take away
            return
        net = json.loads(self._docker("network", "inspect", self.NETWORK))[0]
        bridge = (net.get("Options") or {}).get("com.docker.network.bridge.name") or "br-" + net["Id"][:12]
        # Docker answers a job's lookups, and asks these on the job's behalf.
        resolv = self._docker(*helper, "--network", self.NETWORK, "--entrypoint", "cat", image, "/etc/resolv.conf")
        listed = re.search(r"^# ExtServers: \[(.*)\]", resolv, re.M)
        if not listed:
            raise OSError("no job starts, because Docker doesn't say which nameservers it uses: update it")
        nameservers = [n for n in listed[1].split() if re.fullmatch(r"\d+(\.\d+){3}", n)]
        try:
            self._docker(*nft, asks=fence_rules(bridge, nameservers))
        except OSError as e:
            raise OSError(f"no job starts, because they can't be kept off this machine's network "
                          f"(README.md, Your local network): {e}") from None

    def keep(self, now=None):
        """Starts a container that adds what jobs used since the last time, when some of it is new or once a day."""
        now = time.time() if now is None else now
        used = []
        for kind, most in KEPT_MAX.items():
            used += sorted((u for u in self._used if u.startswith(kind + "/")), key=self._used.get, reverse=True)[:most]
        if not used or now < self._retry_keep or (set(used) <= self._kept and now < self._next_keep):
            return
        self._retry_keep = now + 60   # one at a time, and no loop when it can't start
        with open(self.keeper) as f:
            script = f.read()
        arch = {"x86_64": "amd64", "aarch64": "arm64"}.get(os.uname().machine, "amd64")
        self._docker("run", "-d", "--rm", "--init", "--name", "runner-cache", "--network", self.NETWORK,
                     "--cpus", "1", "--memory", "1g", "--cap-drop", "ALL", "--security-opt", "no-new-privileges",
                     "--user", "root", "--mount", f"type=volume,src={self.VOLUME},dst={self.CACHE}",
                     "-e", "ARCH=" + arch, "-e", "WANTED=" + " ".join(used),
                     "--entrypoint", "python3", self.IMAGE, "-c", script, self.CACHE)
        log("keep for the next jobs: " + ", ".join(sorted(set(used) - self._kept) or ["nothing new"]))
        self._kept, self._used, self._next_keep = self._kept | set(used), {}, now + 86400

    def _note(self, name):
        """What the job in this container used, from the names of the files it made."""
        try:
            for m in USED.finditer(self._docker("diff", name)):
                self._used[f"{m.lastgroup}/{m[m.lastgroup]}"] = time.time()
        except (OSError, subprocess.SubprocessError) as e:
            log(f"couldn't see what {name} used: {e}")

    def vms(self):
        ids = self._docker("ps", "-aq", "--filter", f"label={self.LABEL}").split()
        out = []
        for c in json.loads(self._docker("inspect", *ids)) if ids else []:
            # The job image has the label too, so a container someone starts from it by hand shows up here.
            if not c["Name"].lstrip("/").startswith(PREFIX):
                continue
            state = c["State"]
            status = "running"
            if state["Status"] in ("exited", "dead"):
                status = "failed" if state["ExitCode"] else "finished"
            out.append({"name": c["Name"].lstrip("/"), "createdAt": c["Created"], "status": status,
                        "status_message": f"exit code {state['ExitCode']}" + (", out of memory" if state.get("OOMKilled") else "")})
        return out

    def create(self, name, pool, jit):
        # The runner's config goes in its environment, never on the command
        # line.
        self._docker("run", "-d", "--init", "--name", name, "--label", self.LABEL, "--network", self.NETWORK,
                     "--cpus", str(pool["cpu"]), "--memory", f"{int(pool['memory_mb'])}m", "--pids-limit", "4096",
                     "--cap-drop", "ALL", "--security-opt", "no-new-privileges",
                     "--mount", f"type=volume,src={self.VOLUME},dst={self.CACHE},readonly",
                     "-e", f"JUMPSTART_PROVIDERS={self.CACHE}/providers", "-e", f"JUMPSTART_TERRAFORM={self.CACHE}/terraform",
                     "-e", f"ACTIONS_RUNNER_ACTION_ARCHIVE_CACHE={self.CACHE}/actions",
                     "-e", "ACTIONS_RUNNER_INPUT_JITCONFIG",
                     "--workdir", "/home/runner", pool.get("image") or self.IMAGE, "sh", "-c", START.format(cache=self.CACHE),
                     env={"ACTIONS_RUNNER_INPUT_JITCONFIG": jit})

    def delete_vm(self, name):
        self._note(name)
        self._docker("rm", "-f", "-v", name)


def fence_rules(bridge, nameservers):
    """nftables rules for what comes from the job network's bridge: the internet, and lookups at
    the machine's own nameservers. Before Docker's own rules, and in a table of our own."""
    lookups = "".join(f"\n    ip daddr {n} meta l4proto {{ tcp, udp }} th dport 53 accept" for n in nameservers)
    return f"""table inet jumpstart-runners
delete table inet jumpstart-runners
table inet jumpstart-runners {{
  chain forward {{
    type filter hook forward priority -10; policy accept;
    iifname != "{bridge}" accept
    ct state established,related accept{lookups}
    meta nfproto ipv6 reject
    ip daddr {{ {", ".join(LOCAL)} }} reject
  }}
  chain input {{
    type filter hook input priority -10; policy accept;
    iifname != "{bridge}" accept
    ct state established,related accept{lookups}
    reject
  }}
}}
"""


def startup_script(os_name):
    """Runs inside the VM: install the pinned runner if the image lacks it, take one job."""
    platform = "osx-arm64" if os_name == "macos" else "linux-arm64"
    return f"""set -eu
dir="$HOME/actions-runner"
if [ ! -x "$dir/run.sh" ]; then
  v={RUNNER_VERSION}
  tgz="actions-runner-{platform}-$v.tar.gz"
  # The release notes carry each download's SHA-256.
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


def age_of(created, now):
    try:
        return now - datetime.fromisoformat(created.replace("Z", "+00:00")).timestamp()
    except ValueError:
        return 0


def age(vm, now):
    return age_of(vm.get("createdAt") or "", now)


def owner(name):
    """(pool, machine) from jumpstart-<pool>.<machine>-<8 hex>. Orchard's names have no machine."""
    pool, _, machine = name[len(PREFIX):].rsplit("-", 1)[0].partition(".")
    return pool, machine or None


def pool_of(name, pools):
    pool = owner(name)[0]
    return pool if pool in pools else None


def pools_for(cfg, host):
    """The pools this host serves, and the names of the ones it doesn't."""
    mine = {n: p for n, p in cfg["pools"].items() if (p.get("runtime") == "docker") == (host == "docker")}
    return mine, set(cfg["pools"]) - set(mine)


def docker_pool(text):
    """(name, pool) from --pool pc:cpu=2,memory_mb=3072,idle=1,max=2. What is left out has these defaults."""
    name, _, rest = text.partition(":")
    pool = {"cpu": 2, "memory_mb": 3072, "idle": 1, "max": 2}
    for item in filter(None, rest.split(",")):
        key, _, value = item.partition("=")
        if key not in pool or not value.isdigit():
            raise argparse.ArgumentTypeError(f"{item!r}: use {', '.join(pool)}, each with a whole number")
        pool[key] = int(value)
    if not POOL.fullmatch(name) or pool["max"] < 1 or pool["idle"] > pool["max"] or pool["cpu"] < 1:
        raise argparse.ArgumentTypeError(f"{text!r}: needs a pool name, cpu and max of 1 or more, and idle no higher than max")
    return name, {"label": PREFIX + name, "os": "linux", "runtime": "docker", **pool}


def settings(args):
    """The bridge's settings, from --config or a Docker machine's flags."""
    if args.config:
        with open(args.config, encoding="utf-8-sig") as f:   # PowerShell writes a byte order mark
            return json.load(f)
    if not (args.host == "docker" and args.org and (args.access or (args.app and args.installation))):
        sys.exit("Give --config, or for --host docker: --org, --access and --pool.")
    return {"github_org": args.org, "access": args.access, "github_app_id": args.app, "github_app_installation_id": args.installation,
            "machine": args.machine, "local_network": args.local_network, "pools": dict(args.pool)}


def reconcile(pools, host, github, others=(), now=None, rand=secrets.token_hex):
    """One pass: remove finished or stuck VMs and runners, then top up each pool.

    others: pools another bridge serves. Their VMs and runners are left alone,
    and so are the runners of other machines that serve the same pool.
    """
    now = time.time() if now is None else now
    vms = host.vms()
    vm_names = {vm["name"] for vm in vms}
    runners = {n: r for n, r in github.runners().items()
               if n in vm_names or (owner(n)[1] == host.machine and pool_of(n, others) is None)}
    live = []
    for vm in vms:
        name, runner, a = vm["name"], runners.get(vm["name"]), age(vm, now)
        busy = runner is not None and runner.get("busy", False)
        reason = None
        if pool_of(name, pools) is None:
            reason = "its pool is no longer configured"
        elif vm.get("status") == "finished":
            reason = "its runner finished its job"
        elif vm.get("status") == "failed":
            # Wait before replacing a container that failed at once.
            if a > RETRY_WAIT or not isinstance(host, Docker):
                reason = f"it failed: {vm.get('status_message', '')}"
        elif a > 2 * MAX_AGE:
            reason = "it is older than the maximum job time"
        elif busy:
            pass
        elif a > MAX_AGE:
            reason = "it has waited long enough; a fresh one replaces it"
        elif runner is None and a > BOOT_GRACE:
            reason = "its runner finished its job"
        elif runner is not None and runner.get("status") != "online" and a > BOOT_GRACE:
            reason = "its runner never came online"
        if reason:
            # GitHub first: it refuses if the runner has just taken a job.
            if runner is not None and not github.delete_runner(runner["id"]) and vm.get("status") == "running" and a <= 2 * MAX_AGE:
                live.append(vm)
                continue
            log(f"delete {name}: {reason}")
            host.delete_vm(name)
            continue
        live.append(vm)
    # A registered runner whose VM is gone will never run a job.
    for name, runner in runners.items():
        if name not in vm_names and runner.get("status") != "online":
            log(f"delete runner {name}: nothing runs it")
            github.delete_runner(runner["id"])
    created = []
    for pool_name, pool in sorted(pools.items()):
        mine = [vm for vm in live if pool_of(vm["name"], pools) == pool_name]
        idle = [vm for vm in mine if not runners.get(vm["name"], {}).get("busy", False)]
        want = min(int(pool["idle"]) - len(idle), int(pool["max"]) - len(mine))
        for _ in range(max(want, 0)):
            name = f"{PREFIX}{pool_name}{'.' + host.machine if host.machine else ''}-{rand(4)}"
            jit = github.jit_config(name, pool["label"])
            host.create(name, pool, jit)
            log(f"create {name} in pool {pool_name}")
            created.append(name)
    return created


def drain(host, github):
    """On stop: take the idle runners away, so no job lands here. Busy ones finish."""
    runners = github.runners()
    for vm in host.vms():
        runner = runners.get(vm["name"])
        if runner is not None and (runner.get("busy") or not github.delete_runner(runner["id"])):
            log(f"leave {vm['name']}: it is on a job")
            continue
        host.delete_vm(vm["name"])
        log(f"delete {vm['name']}: stopping")


class Stop(Exception):
    pass


def on_sigterm(signum, frame):
    raise Stop


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--config", help="terraform output -json onprem_bridge, saved to a file")
    ap.add_argument("--host", choices=sorted(POLL), default="orchard", help="where the runners run (default: orchard)")
    ap.add_argument("--image-dir", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "runner"),
                    help="docker: the folder with the job image's Dockerfile")
    ap.add_argument("--org", help="docker: the GitHub org")
    ap.add_argument("--access", help="docker: this machine's line of the GitHub access app, from the runner_machines output")
    ap.add_argument("--keys", default=os.path.expanduser("~/.jumpstart-runners"),
                    help="the folder with this machine's key (default: ~/.jumpstart-runners)")
    ap.add_argument("--app", type=int, help="docker, instead of --access: a runner GitHub App's ID")
    ap.add_argument("--installation", type=int, help="docker, with --app: its installation ID on the org")
    ap.add_argument("--machine", help="docker: this machine's name, shown in its runners' names (default: from Docker's own ID)")
    ap.add_argument("--pool", type=docker_pool, action="append", default=[], metavar="NAME:cpu=2,memory_mb=3072,idle=1,max=2",
                    help="docker: a pool this machine serves; repeat for more")
    ap.add_argument("--local-network", action="store_true",
                    help="docker: let jobs reach this machine and its network, which they can't otherwise")
    ap.add_argument("--once", action="store_true", help="one pass, then exit")
    args = ap.parse_args(argv)
    cfg = settings(args)
    if not cfg or not cfg.get("pools"):
        sys.exit("No on-prem pools in the config: set ci.runners.onprem in jumpstart.yaml.")
    pools, others = pools_for(cfg, args.host)
    if not pools:
        sys.exit(f"None of the config's pools is for --host {args.host}: docker serves runtime docker, orchard the rest.")
    machine = cfg.get("machine")
    if machine and not MACHINE.fullmatch(machine):
        sys.exit(f"machine {machine!r}: up to 20 lowercase letters, digits or dashes, starting with a letter.")
    env = os.environ
    github = GitHub(cfg["github_org"], signed_in_machine(args.keys, cfg["access"]) if cfg.get("access") else
                    RunnerApp(cfg["github_app_id"], cfg["github_app_installation_id"], env["GITHUB_APP_KEY_FILE"]))
    if args.host == "docker":
        host = Docker(args.image_dir, machine, local_network=cfg.get("local_network", False))
        signal.signal(signal.SIGTERM, on_sigterm)
    else:
        host = Orchard(cfg["orchard_url"], env["ORCHARD_SERVICE_ACCOUNT_NAME"],
                       env["ORCHARD_SERVICE_ACCOUNT_TOKEN"], env.get("ORCHARD_CA_FILE"))
    failed = (urllib.error.URLError, OSError, KeyError, ValueError, subprocess.SubprocessError)
    try:
        while True:
            try:
                if args.host == "docker":
                    host.prepare()
                reconcile(pools, host, github, others)
                if args.host == "docker":
                    host.keep()
            except failed as e:
                log(f"pass failed, retrying: {e}")
                if args.once:
                    return 1
            if args.once:
                return 0
            time.sleep(POLL[args.host])
    except Stop:
        signal.signal(signal.SIGTERM, signal.SIG_IGN)
        try:
            drain(host, github)
        except failed as e:
            log(f"couldn't clear every idle runner; the next start does: {e}")
        return 0


if __name__ == "__main__":
    sys.exit(main())
