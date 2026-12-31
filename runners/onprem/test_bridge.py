"""Unit tests for bridge.py's passes, with fake Orchard, Docker and GitHub.

  python3 -m unittest test_bridge.py
"""
import argparse
import hashlib
import io
import itertools
import json
import os
import pathlib
import subprocess
import sys
import tarfile
import tempfile
import time
import types
import unittest
import unittest.mock
import urllib.error
import zipfile
from datetime import datetime, timezone

import bridge

sys.path.insert(0, str(pathlib.Path(__file__).parent.parent / "docker"))
import cache

NOW = datetime(2026, 12, 16, 12, 0, tzinfo=timezone.utc).timestamp()


def at(seconds_ago):
    return datetime.fromtimestamp(NOW - seconds_ago, timezone.utc).isoformat().replace("+00:00", "Z")


class FakeOrchard:
    machine = None

    def __init__(self, vms):
        self._vms = {vm["name"]: vm for vm in vms}
        self.created, self.deleted = [], []

    def vms(self):
        return list(self._vms.values())

    def create(self, name, pool, jit):
        spec = bridge.vm_spec(name, pool, jit)
        self.created.append(spec)
        self._vms[spec["name"]] = {"name": spec["name"], "createdAt": at(0), "status": "pending"}

    def delete_vm(self, name):
        self.deleted.append(name)
        self._vms.pop(name, None)


class FakeGitHub:
    def __init__(self, runners, on_a_job=()):
        self._runners, self._on_a_job = runners, on_a_job
        self.deleted, self.jit = [], []

    def runners(self):
        return dict(self._runners)

    def jit_config(self, name, label):
        self.jit.append((name, label))
        return "jit-" + name

    def delete_runner(self, runner_id):
        if runner_id in self._on_a_job:
            return False
        self.deleted.append(runner_id)
        return True


CFG = {"pools": {
    "mac": {"label": "jumpstart-mac", "os": "macos", "image": "img", "cpu": 4, "memory_mb": 7168, "disk_gb": 50,
            "idle": 1, "max": 2, "worker_labels": {"kind": "mac"}},
    "linux": {"label": "jumpstart-linux", "os": "linux", "image": "img", "cpu": 4, "memory_mb": 8192, "disk_gb": 50,
              "idle": 2, "max": 3, "worker_labels": {}},
}}


def names():
    counter = itertools.count()
    return lambda n: f"{next(counter):08x}"


class Reconcile(unittest.TestCase):
    def test_empty_cluster_fills_idle(self):
        o, g = FakeOrchard([]), FakeGitHub({})
        created = bridge.reconcile(CFG["pools"], o, g, now=NOW, rand=names())
        self.assertEqual(sorted(n.rsplit("-", 1)[0] for n in created),
                         ["jumpstart-linux", "jumpstart-linux", "jumpstart-mac"])
        mac = next(s for s in o.created if s["name"].startswith("jumpstart-mac-"))
        self.assertEqual((mac["runtime"], mac["os"], mac["labels"]), ("tart", "darwin", {"kind": "mac"}))
        self.assertEqual(mac["startup_script"]["env"]["JUMPSTART_JIT_CONFIG"], "jit-" + mac["name"])
        linux = next(s for s in o.created if s["name"].startswith("jumpstart-linux-"))
        self.assertEqual(linux["runtime"], "vetu")

    def test_finished_job_vm_is_replaced(self):
        # mac VM booted long ago; its runner is gone: the job ran.
        o = FakeOrchard([{"name": "jumpstart-mac-aaaaaaaa", "createdAt": at(1200), "status": "running"}])
        g = FakeGitHub({})
        bridge.reconcile({"mac": CFG["pools"]["mac"]}, o, g, now=NOW, rand=names())
        self.assertEqual(o.deleted, ["jumpstart-mac-aaaaaaaa"])
        self.assertEqual(len(o.created), 1)

    def test_busy_runner_counts_against_max_not_idle(self):
        o = FakeOrchard([
            {"name": "jumpstart-mac-aaaaaaaa", "createdAt": at(1200), "status": "running"},
        ])
        g = FakeGitHub({"jumpstart-mac-aaaaaaaa": {"id": 1, "status": "online", "busy": True}})
        bridge.reconcile({"mac": CFG["pools"]["mac"]}, o, g, now=NOW, rand=names())
        self.assertEqual(o.deleted, [])
        self.assertEqual(len(o.created), 1)  # one idle more, max 2

    def test_max_is_a_ceiling(self):
        o = FakeOrchard([
            {"name": "jumpstart-mac-aaaaaaaa", "createdAt": at(1200), "status": "running"},
            {"name": "jumpstart-mac-bbbbbbbb", "createdAt": at(1200), "status": "running"},
        ])
        g = FakeGitHub({
            "jumpstart-mac-aaaaaaaa": {"id": 1, "status": "online", "busy": True},
            "jumpstart-mac-bbbbbbbb": {"id": 2, "status": "online", "busy": True},
        })
        bridge.reconcile({"mac": CFG["pools"]["mac"]}, o, g, now=NOW, rand=names())
        self.assertEqual(o.created, [])

    def test_booting_vm_is_left_alone(self):
        o = FakeOrchard([{"name": "jumpstart-mac-aaaaaaaa", "createdAt": at(60), "status": "pending"}])
        g = FakeGitHub({"jumpstart-mac-aaaaaaaa": {"id": 1, "status": "offline", "busy": False}})
        bridge.reconcile({"mac": CFG["pools"]["mac"]}, o, g, now=NOW, rand=names())
        self.assertEqual((o.deleted, o.created, g.deleted), ([], [], []))

    def test_stuck_and_failed_vms_are_removed_with_their_runner(self):
        o = FakeOrchard([
            {"name": "jumpstart-mac-aaaaaaaa", "createdAt": at(1200), "status": "running"},
            {"name": "jumpstart-mac-bbbbbbbb", "createdAt": at(30), "status": "failed", "status_message": "no image"},
        ])
        g = FakeGitHub({
            "jumpstart-mac-aaaaaaaa": {"id": 1, "status": "offline", "busy": False},
            "jumpstart-mac-bbbbbbbb": {"id": 2, "status": "offline", "busy": False},
        })
        bridge.reconcile({"mac": CFG["pools"]["mac"]}, o, g, now=NOW, rand=names())
        self.assertEqual(sorted(o.deleted), ["jumpstart-mac-aaaaaaaa", "jumpstart-mac-bbbbbbbb"])
        self.assertEqual(sorted(g.deleted), [1, 2])

    def test_orphan_runner_and_unknown_pool(self):
        o = FakeOrchard([{"name": "jumpstart-gone-aaaaaaaa", "createdAt": at(30), "status": "running"}])
        g = FakeGitHub({"jumpstart-mac-cccccccc": {"id": 7, "status": "offline", "busy": False}})
        bridge.reconcile({"mac": dict(CFG["pools"]["mac"], idle=0)}, o, g, now=NOW, rand=names())
        self.assertEqual(o.deleted, ["jumpstart-gone-aaaaaaaa"])
        self.assertEqual(g.deleted, [7])

    def test_startup_script_checks_the_runner_checksum(self):
        s = bridge.startup_script("macos")
        self.assertIn("BEGIN SHA osx-arm64", s)
        self.assertIn('--jitconfig "$JUMPSTART_JIT_CONFIG"', s)

    def test_long_waiting_runner_is_replaced_but_a_busy_one_is_not(self):
        old = bridge.MAX_AGE + 60
        o = FakeOrchard([
            {"name": "jumpstart-mac-aaaaaaaa", "createdAt": at(old), "status": "running"},
            {"name": "jumpstart-mac-bbbbbbbb", "createdAt": at(old), "status": "running"},
            {"name": "jumpstart-mac-cccccccc", "createdAt": at(old), "status": "running"},
            {"name": "jumpstart-mac-dddddddd", "createdAt": at(2 * bridge.MAX_AGE + 60), "status": "running"},
        ])
        online = {"status": "online", "busy": False}
        g = FakeGitHub({
            "jumpstart-mac-aaaaaaaa": {"id": 1, **online},
            "jumpstart-mac-bbbbbbbb": {"id": 2, "status": "online", "busy": True},
            "jumpstart-mac-cccccccc": {"id": 3, **online},   # took a job after GitHub listed it
            "jumpstart-mac-dddddddd": {"id": 4, "status": "online", "busy": True},
        }, on_a_job=(2, 3, 4))
        bridge.reconcile({"mac": CFG["pools"]["mac"]}, o, g, now=NOW, rand=names())
        self.assertEqual(sorted(o.deleted), ["jumpstart-mac-aaaaaaaa", "jumpstart-mac-dddddddd"])

    def test_other_bridges_pools_are_left_alone(self):
        cfg = {"pools": {**CFG["pools"], "pc": {"label": "jumpstart-pc", "os": "linux", "runtime": "docker",
                                               "cpu": 2, "memory_mb": 3072, "idle": 1, "max": 3}}}
        pools, others = bridge.pools_for(cfg, "orchard")
        self.assertEqual((sorted(pools), others), (["linux", "mac"], {"pc"}))
        self.assertEqual(bridge.pools_for(cfg, "docker"), ({"pc": cfg["pools"]["pc"]}, {"linux", "mac"}))
        o, g = FakeOrchard([]), FakeGitHub({"jumpstart-pc-aaaaaaaa": {"id": 9, "status": "offline", "busy": False}})
        bridge.reconcile(pools, o, g, others, now=NOW, rand=names())
        self.assertEqual(g.deleted, [])


PC = {"pc": {"label": "jumpstart-pc", "os": "linux", "runtime": "docker", "cpu": 2, "memory_mb": 3072, "idle": 2, "max": 3}}


class FakeEngine:
    """The docker command: containers by name, and every call it got."""

    def __init__(self, containers=(), image_age=0, build_fails=False, engine_id="engine-1"):
        self.engine_id, self.diff = engine_id, ""
        self.containers = {c["Name"].lstrip("/"): c for c in containers}
        self.image_age, self.build_fails, self.calls, self.envs = image_age, build_fails, [], []
        self.asked, self.nft_fails = [], False
        self.resolv = "nameserver 127.0.0.11\n# ExtServers: [192.168.65.7 host(127.0.0.53)]\n"

    def __call__(self, argv, env=None, input=None, **kw):
        args = argv[1:]
        self.calls.append(args)
        self.envs.append(env)
        out, code = "", 0
        if args[:2] == ["ps", "-aq"]:
            out = "\n".join(self.containers)
        elif args[0] == "info":
            out = self.engine_id
        elif args[:2] == ["inspect", "-f"]:
            out = "sha256:controller\n"
        elif args[:2] == ["network", "inspect"]:
            out = json.dumps([{"Id": "0123456789abcdef", "Options": {}}])
        elif "cat" in args and args[0] == "run":
            out = self.resolv
        elif "nft" in args:
            self.asked.append(input)
            code = int(self.nft_fails)
        elif args[0] == "inspect":
            out = json.dumps([self.containers[n] for n in args[1:]])
        elif args[0] == "images":
            out = "" if self.image_age is None else "sha256:1"
        elif args[:2] == ["image", "inspect"]:
            out = at(self.image_age)
        elif args[0] == "build" and self.build_fails:
            code = 1
        elif args[0] == "diff":
            out = self.diff
        elif args[0] == "rm":
            self.containers.pop(args[-1])
        return subprocess.CompletedProcess(argv, code, out, "no network")

    def named(self, *start):
        return [c for c in self.calls if c[:len(start)] == list(start)]


def container(name, seconds_ago, status="running", code=0):
    return {"Name": "/" + name, "Created": at(seconds_ago), "State": {"Status": status, "ExitCode": code}}


class DockerHost(unittest.TestCase):
    def host(self, *containers, machine="desktop", **kw):
        engine = FakeEngine(containers, **kw)
        return bridge.Docker("/app/runner", machine, run=engine, keeper="../docker/cache.py"), engine

    def test_a_job_container_is_locked_down(self):
        host, engine = self.host()
        created = bridge.reconcile(PC, host, FakeGitHub({}), now=NOW, rand=names())
        self.assertEqual(len(created), 2)
        run = engine.named("run")[0]
        line = " ".join(run)
        for flag in ("--cap-drop ALL", "--security-opt no-new-privileges", "--memory 3072m", "--cpus 2",
                     "--network jumpstart-runners", "jumpstart-runner sh -c mkdir", "exec ./run.sh"):
            self.assertIn(flag, line)
        for never in (" -v ", "--volume", "--privileged", "docker.sock"):
            self.assertNotIn(never, line.replace("--device", ""))
        # Public tools are all it shares with other jobs, and it can't write there.
        self.assertEqual([run[i + 1] for i, a in enumerate(run) if a == "--mount"],
                         ["type=volume,src=jumpstart-cache,dst=/opt/jumpstart-cache,readonly"])
        # The single-use config is in the environment, not on the command line.
        self.assertNotIn("jit-", line)
        env = engine.envs[engine.calls.index(run)]
        self.assertEqual(env["ACTIONS_RUNNER_INPUT_JITCONFIG"], "jit-" + created[0])

    def test_machines_share_a_pool_without_touching_each_others_runners(self):
        gone = {"status": "offline", "busy": False}
        host, engine = self.host(container("jumpstart-pc.desktop-aaaaaaaa", 90))
        g = FakeGitHub({
            "jumpstart-pc.desktop-aaaaaaaa": {"id": 1, "status": "online", "busy": False},
            "jumpstart-pc.desktop-bbbbbbbb": {"id": 2, **gone},   # this machine's, its container is gone
            "jumpstart-pc.mac-cccccccc": {"id": 3, **gone},       # still starting on the Mac
            "jumpstart-pc.my-desktop-dddddddd": {"id": 4, **gone},
            "jumpstart-pc-eeeeeeee": {"id": 5, **gone},           # no machine in the name: not known to be ours
        })
        created = bridge.reconcile(PC, host, g, now=NOW, rand=names())
        self.assertEqual(g.deleted, [2])
        # The other machine's runners don't count: this one still keeps its own two idle.
        self.assertEqual((created, g.jit), (["jumpstart-pc.desktop-00000000"], [("jumpstart-pc.desktop-00000000", "jumpstart-pc")]))

    def test_a_container_from_before_machine_names_is_still_managed(self):
        host, engine = self.host(container("jumpstart-pc-aaaaaaaa", 90), container("jumpstart-pc-bbbbbbbb", 90, "exited"))
        g = FakeGitHub({"jumpstart-pc-aaaaaaaa": {"id": 1, "status": "online", "busy": True}})
        created = bridge.reconcile(PC, host, g, now=NOW, rand=names())
        self.assertEqual((sorted(engine.containers), len(created), g.deleted), (["jumpstart-pc-aaaaaaaa"], 2, []))

    def test_a_container_someone_else_started_is_left_alone(self):
        host, engine = self.host(container("trying_the_image", 90))
        bridge.reconcile(PC, host, FakeGitHub({}), now=NOW, rand=names())
        bridge.drain(host, FakeGitHub({}))
        self.assertEqual((sorted(engine.containers), engine.named("rm")), (["trying_the_image"], []))

    def test_an_unnamed_machine_gets_a_name_of_its_own(self):
        got = []
        for engine_id in ("engine-1", "engine-1", "engine-2"):
            host, _ = self.host(machine=None, engine_id=engine_id)
            host.prepare(now=NOW)
            got.append(host.machine)
        self.assertEqual(got[0], got[1])
        self.assertNotEqual(got[0], got[2])
        self.assertRegex(got[0], "^[0-9a-f]{6}$")
        host, _ = self.host(machine=None, engine_id="")
        self.assertRaises(OSError, host.prepare, now=NOW)

    def test_a_finished_container_is_replaced_at_once(self):
        host, engine = self.host(container("jumpstart-pc-aaaaaaaa", 40, "exited"))
        created = bridge.reconcile(PC, host, FakeGitHub({}), now=NOW, rand=names())
        self.assertEqual((list(engine.containers), len(created)), ([], 2))

    def test_a_container_that_fails_at_once_is_not_replaced_in_a_loop(self):
        host, engine = self.host(container("jumpstart-pc-aaaaaaaa", 5, "exited", 1), container("jumpstart-pc-bbbbbbbb", 5, "exited", 1))
        self.assertEqual(bridge.reconcile(PC, host, FakeGitHub({}), now=NOW, rand=names()), [])
        self.assertEqual(len(bridge.reconcile(PC, host, FakeGitHub({}), now=NOW + 120, rand=names())), 2)
        self.assertEqual(engine.containers, {})

    def test_stopping_takes_idle_runners_away_and_lets_jobs_finish(self):
        host, engine = self.host(container("jumpstart-pc-aaaaaaaa", 90), container("jumpstart-pc-bbbbbbbb", 90),
                                 container("jumpstart-pc-cccccccc", 90))
        g = FakeGitHub({
            "jumpstart-pc-aaaaaaaa": {"id": 1, "status": "online", "busy": False},
            "jumpstart-pc-bbbbbbbb": {"id": 2, "status": "online", "busy": True},
            "jumpstart-pc-cccccccc": {"id": 3, "status": "online", "busy": False},   # just took a job
        }, on_a_job=(2, 3))
        bridge.drain(host, g)
        self.assertEqual((sorted(engine.containers), g.deleted), (["jumpstart-pc-bbbbbbbb", "jumpstart-pc-cccccccc"], [1]))

    def used(self, host, engine, *paths):
        engine.containers["jumpstart-pc-aaaaaaaa"] = container("jumpstart-pc-aaaaaaaa", 40, "exited")
        engine.diff = "\n".join("A " + p for p in paths)
        host.delete_vm("jumpstart-pc-aaaaaaaa")

    def wanted(self, engine):
        return [next(a for a in run if a.startswith("WANTED=")).removeprefix("WANTED=").split() for run in engine.named("run")]

    def test_what_a_job_used_is_kept_for_the_next(self):
        host, engine = self.host()
        host.keep(now=NOW)
        self.assertEqual(engine.named("run"), [])
        sha, work = "3d3c42e5aac5ba805825da76410c181273ba90b1", "/home/runner/_work"
        aws = work + "/jumpstart/jumpstart/infra/logs/.terraform/providers/registry.terraform.io/hashicorp/aws/6.75.0/linux_amd64"
        self.used(host, engine, aws,
                  "/home/runner/.terraform.d/plugin-cache/registry.terraform.io/hashicorp/aws/6.75.0/linux_amd64",
                  "/tmp/registry.terraform.io/hashicorp/aws/6.75.0/linux_amd64/terraform-provider-aws",
                  "/tmp/registry.terraform.io/hashicorp/$(id)/1.0.0/linux_amd64",
                  "/tmp/elsewhere.example/hashicorp/aws/6.75.0/linux_amd64",
                  f"{work}/_actions/actions/checkout/{sha}", f"{work}/_actions/actions/checkout/{sha}/dist", f"{work}/_actions/actions/checkout/v7",
                  f"{work}/_tool/node/22.24.0", f"{work}/_tool/node/22.24.0/x64.complete",
                  f"{work}/_tool/node/20.1.0",   # a link to one kept earlier, not a download
                  f"{work}/.jumpstart/terraform-1.17.2")
        for later in (0, 5, 3600):
            host.keep(now=NOW + later)
        everything = ["provider/hashicorp/aws/6.75.0", "action/actions/checkout/" + sha, "node/22.24.0", "terraform/1.17.2"]
        self.assertEqual(self.wanted(engine), [everything])
        run, = engine.named("run")
        self.assertIn("type=volume,src=jumpstart-cache,dst=/opt/jumpstart-cache", run)
        # Nothing new: once a day, and only what was used since, so the rest can expire.
        self.used(host, engine, aws)
        host.keep(now=NOW + 7200)
        self.assertEqual(len(engine.named("run")), 1)
        host.keep(now=NOW + 90000)
        host.keep(now=NOW + 900000)
        self.assertEqual(self.wanted(engine), [everything, everything[:1]])

    def test_a_job_finds_node_that_is_not_too_old(self):
        with tempfile.TemporaryDirectory() as folder:
            home = pathlib.Path(folder)
            for version, days in (("22.24.0", 1), ("22.20.0", 31)):
                (home / "cache/node" / version).mkdir(parents=True)
                os.utime(home / "cache/node" / version, (time.time() - days * 86400,) * 2)
            (home / "run.sh").write_text("#!/bin/sh\necho started\n")
            (home / "run.sh").chmod(0o755)
            for shared in ("cache", "empty"):
                out = subprocess.run(["sh", "-c", bridge.START.format(cache=home / shared)], cwd=home, capture_output=True, text=True)
                self.assertEqual(out.stdout, "started\n")
                self.assertEqual([p.name for p in (home / "_work/_tool/node").iterdir()], ["22.24.0"])

    def test_jobs_are_kept_off_the_machines_network(self):
        host, engine = self.host()
        host.prepare(now=NOW)
        host.prepare(now=NOW + 60)
        [rules] = engine.asked
        for line in ('iifname != "br-0123456789ab" accept', "ip daddr 192.168.65.7 meta l4proto { tcp, udp } th dport 53 accept", "192.168.0.0/16"):
            self.assertIn(line, rules)
        self.assertNotIn("127.0.0.53", rules)   # Docker asks that one itself
        nft = next(c for c in engine.calls if "nft" in c)
        self.assertIn("--network host --cap-add NET_ADMIN --entrypoint nft sha256:controller", " ".join(nft))
        host.prepare(now=NOW + 3601)            # in case something took the rules away
        self.assertEqual(engine.asked, [rules, rules])

    def test_no_job_starts_where_that_fails(self):
        host, engine = self.host()
        engine.nft_fails = True
        with self.assertRaisesRegex(OSError, "Your local network"):
            host.prepare(now=NOW)
        self.assertRaises(OSError, host.prepare, now=NOW + 5)
        host, engine = self.host()
        engine.resolv = "nameserver 127.0.0.11\n"
        self.assertRaisesRegex(OSError, "nameservers", host.prepare, now=NOW)
        self.assertEqual(engine.asked, [])

    def test_a_machine_can_let_jobs_reach_its_network(self):
        host, engine = self.host()
        host.local_network, engine.nft_fails = True, True   # nothing to take away
        host.prepare(now=NOW)
        self.assertEqual(engine.asked, ["table inet jumpstart-runners\ndelete table inet jumpstart-runners\n"])

    def test_image_is_built_when_missing_or_old(self):
        for age, builds in ((None, 1), (3600, 0), (bridge.IMAGE_AGE + 60, 1)):
            host, engine = self.host(image_age=age)
            host.prepare(now=NOW)
            self.assertEqual(len(engine.named("build")), builds, age)

    def test_a_failed_rebuild_keeps_the_old_image(self):
        host, engine = self.host(image_age=bridge.IMAGE_AGE + 60, build_fails=True)
        host.prepare(now=NOW)
        host.prepare(now=NOW + 60)
        self.assertEqual(len(engine.named("build")), 1)
        host, _ = self.host(image_age=None, build_fails=True)
        self.assertRaises(OSError, host.prepare, now=NOW)


class Cache(unittest.TestCase):
    """What fills the volume jobs share (../docker/cache.py)."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = pathlib.Path(folder.name)
        self.web = {}

    def get(self, url, file=None, sha256=None):
        """cache.fetch, from a web of its own."""
        with unittest.mock.patch("urllib.request.urlopen", lambda asked, timeout: io.BytesIO(self.web[asked])):
            return cache.fetch(url, file, sha256)

    def add(self, wanted):
        cache.add(self.root, wanted, "amd64", self.get)

    def fill(self, *used):
        with unittest.mock.patch("builtins.print"):
            return cache.fill(self.root, used, "amd64", self.get)

    def zipped(self, name):
        packed = io.BytesIO()
        with zipfile.ZipFile(packed, "w") as z:
            z.writestr(name, "binary")
        return packed.getvalue()

    def publish_provider(self, sha=None, url="https://releases.example/aws.zip"):
        self.web[url] = self.zipped("terraform-provider-aws")
        self.web["https://registry.terraform.io/v1/providers/hashicorp/aws/6.75.0/download/linux/amd64"] = json.dumps(
            {"download_url": url, "shasum": sha or hashlib.sha256(self.web[url]).hexdigest()}).encode()

    def publish(self, base, sums, name, content, sha=None):
        self.web[base + name] = content
        self.web[base + sums] = f"{'1' * 64}  other\n{sha or hashlib.sha256(content).hexdigest()}  {name}\n".encode()

    def test_one_is_added_once_and_deleted_when_unused(self):
        self.publish_provider()
        self.assertEqual(self.fill("provider/hashicorp/aws/6.75.0"), 0)
        target = self.root / "providers/registry.terraform.io/hashicorp/aws/6.75.0/linux_amd64"
        self.assertEqual((target / "terraform-provider-aws").read_text(), "binary")
        os.utime(target, (0, 0))
        self.web = {}   # not downloaded again
        self.assertEqual(self.fill("provider/hashicorp/aws/6.75.0"), 0)
        self.assertEqual([p.name for p in self.root.iterdir()], ["providers"])
        cache.prune(self.root, time.time())
        self.assertTrue(target.exists())
        cache.prune(self.root, time.time() + cache.KEEP + 60)
        self.assertFalse(target.exists())

    def test_a_download_that_does_not_match_is_never_seen_by_jobs(self):
        self.publish_provider(sha="0" * 64)
        self.assertRaises(ValueError, self.add, "provider/hashicorp/aws/6.75.0")
        self.publish_provider(url="http://releases.example/aws.zip")
        self.assertRaises(ValueError, self.add, "provider/hashicorp/aws/6.75.0")
        self.publish("https://releases.hashicorp.com/terraform/1.17.2/", "terraform_1.17.2_SHA256SUMS",
                     "terraform_1.17.2_linux_amd64.zip", self.zipped("terraform"), sha="0" * 64)
        self.assertRaises(ValueError, self.add, "terraform/1.17.2")
        self.assertEqual([p.name for p in self.root.iterdir()], [".new"])

    def test_what_went_unused_longest_makes_room(self):
        sha = "a" * 40
        old, older, running, node = (self.root / p for p in (
            "terraform/1.2.0", "terraform/1.1.0", "terraform/1.3.0", "node/22.24.0"))
        for target, days in ((old, 5), (older, 9), (running, 1), (node, 20)):
            target.mkdir(parents=True)
            (target / "file").write_bytes(b"x" * 40)
            os.utime(target, (time.time() - days * 86400,) * 2)
        self.web["https://codeload.github.com/actions/a/tar.gz/" + sha] = b"x" * 40
        with unittest.mock.patch.multiple(cache, MAX=200, ROOM=50):
            self.assertEqual(self.fill("action/actions/a/" + sha), 0)
            self.assertEqual([t.exists() for t in (old, older, running, node)], [True, False, True, True])
            self.assertLessEqual(cache.size(self.root), 200)
        # Full of what may be in use: nothing goes, and nothing is added.
        with unittest.mock.patch.multiple(cache, MAX=100, ROOM=50):
            self.assertEqual(self.fill("terraform/1.3.0", "action/actions/b/" + sha), 1)
            self.assertEqual([t.exists() for t in (old, running, node)], [False, True, True])
            self.assertFalse((self.root / "actions/actions_b").exists())

    def test_terraform_node_and_actions(self):
        self.publish("https://releases.hashicorp.com/terraform/1.17.2/", "terraform_1.17.2_SHA256SUMS",
                     "terraform_1.17.2_linux_amd64.zip", self.zipped("terraform"))
        packed = io.BytesIO()
        with tarfile.open(fileobj=packed, mode="w:gz") as t:
            t.addfile(tarfile.TarInfo("node-v22.24.0-linux-x64/bin/node"))
        self.publish("https://nodejs.org/dist/v22.24.0/", "SHASUMS256.txt", "node-v22.24.0-linux-x64.tar.gz", packed.getvalue())
        sha = "3d3c42e5aac5ba805825da76410c181273ba90b1"
        self.web["https://codeload.github.com/actions/checkout/tar.gz/" + sha] = b"packed"
        for wanted in ("terraform/1.17.2", "node/22.24.0", "action/actions/checkout/" + sha):
            self.add(wanted)
        self.assertTrue(os.access(self.root / "terraform/1.17.2/terraform", os.X_OK))
        self.assertTrue((self.root / "node/22.24.0/x64/bin/node").exists())
        self.assertTrue((self.root / "node/22.24.0/x64.complete").exists())
        self.assertEqual((self.root / f"actions/actions_checkout/{sha}.tar.gz").read_bytes(), b"packed")
        cache.prune(self.root, time.time() + cache.KEEP + 60)
        self.assertEqual([p for p in self.root.rglob("*") if p.is_file()], [])


class DockerFlags(unittest.TestCase):
    """The flags modules/config writes into a machine's command."""

    def test_pool_flag(self):
        self.assertEqual(bridge.docker_pool("pc:cpu=2,memory_mb=4096,idle=0,max=3"),
                         ("pc", {"label": "jumpstart-pc", "os": "linux", "runtime": "docker",
                                 "cpu": 2, "memory_mb": 4096, "idle": 0, "max": 3}))
        self.assertEqual(bridge.docker_pool("pc")[1]["max"], 2)
        for bad in ("", "PC", "pc:idle=3,max=2", "pc:max=0", "pc:cpus=2", "pc:max=-1", "pc:idle"):
            self.assertRaises(argparse.ArgumentTypeError, bridge.docker_pool, bad)

    def test_flags_make_the_same_settings_as_a_config_file(self):
        args = argparse.Namespace(config=None, host="docker", org="acme", access="a,b,c,d,e", app=None, installation=None, machine="mac", local_network=False,
                                  pool=[bridge.docker_pool("pc:idle=1,max=2")])
        cfg = bridge.settings(args)
        self.assertEqual((cfg["github_org"], cfg["access"], cfg["machine"]), ("acme", "a,b,c,d,e", "mac"))
        self.assertEqual(bridge.pools_for(cfg, "docker")[0]["pc"]["label"], "jumpstart-pc")
        args.access, args.app, args.installation = None, 1, 2   # as commands from before the access app have it
        self.assertEqual((bridge.settings(args)["github_app_id"], bridge.settings(args)["github_app_installation_id"]), (1, 2))
        for missing in ("app", "org"):
            setattr(args, missing, None)
            self.assertRaises(SystemExit, bridge.settings, args)


class Tokens(unittest.TestCase):
    def test_a_token_is_used_until_shortly_before_it_runs_out(self):
        asked = []

        class Source:
            def token(self):
                asked.append(1)
                left = 3600 if len(asked) == 1 else 200
                return {"token": f"ghs_{len(asked)}", "expires_at": datetime.fromtimestamp(time.time() + left, timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")}
        g = bridge.GitHub("acme", Source())
        self.assertEqual([g.token(), g.token()], ["ghs_1", "ghs_1"])
        g._expires = 0
        self.assertEqual([g.token(), g.token()], ["ghs_2", "ghs_3"])

    def test_signs_in_with_what_the_settings_name(self):
        made = []
        machine = types.SimpleNamespace(Machine=lambda folder, line: (folder, line))
        with unittest.mock.patch.dict(sys.modules, {"machine": machine}), \
                unittest.mock.patch.object(bridge, "GitHub", lambda org, source: made.append(source)), \
                unittest.mock.patch.object(bridge, "reconcile", lambda *a: []), \
                unittest.mock.patch.object(bridge.Docker, "prepare"), unittest.mock.patch.object(bridge.Docker, "keep"), \
                unittest.mock.patch.dict(os.environ, {"GITHUB_APP_KEY_FILE": "/app.pem"}), unittest.mock.patch.object(bridge.signal, "signal"):
            common = ["--host", "docker", "--org", "acme", "--pool", "pc", "--once"]
            self.assertEqual(bridge.main([*common, "--access", "us-west-2,anchor,profile,role,fn", "--keys", "/config"]), 0)
            self.assertEqual(bridge.main([*common, "--app", "1", "--installation", "2"]), 0)
        self.assertEqual(made[0], ("/config", "us-west-2,anchor,profile,role,fn"))
        self.assertEqual((type(made[1]), made[1].key_file), (bridge.RunnerApp, "/app.pem"))


    def test_with_add_runner_the_app_adds_and_removes_the_runners(self):
        asked = []

        class Machine:
            alias = "machine-desktop"

            def call(self, request):
                asked.append(request)
                return {"removed": False} if "remove" in request else {"name": request["name"], "id": 7, "config": "jit"}
        g = bridge.GitHub("acme", Machine())
        g._call = None   # no call to GitHub with a token
        self.assertEqual((g.jit_config("jumpstart-pc.desktop-00000000", "jumpstart-pc"), g.delete_runner(7)), ("jit", False))
        self.assertEqual(asked, [{"name": "jumpstart-pc.desktop-00000000", "label": "jumpstart-pc"}, {"remove": 7}])


class GitHubErrors(unittest.TestCase):
    def test_delete_runner(self):
        g = bridge.GitHub("acme", None)
        for code, want in ((422, False), (404, True)):
            def call(*a, code=code, **kw):
                raise urllib.error.HTTPError("u", code, "m", {}, io.BytesIO())
            g._call = call
            self.assertEqual(g.delete_runner(5), want)


if __name__ == "__main__":
    unittest.main()
