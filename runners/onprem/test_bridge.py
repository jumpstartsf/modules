"""Unit tests for bridge.py's passes, with fake Orchard, Docker and GitHub.

  python3 -m unittest test_bridge.py
"""
import argparse
import hashlib
import io
import itertools
import json
import pathlib
import subprocess
import sys
import tempfile
import time
import unittest
import urllib.error
import zipfile
from datetime import datetime, timezone

import bridge

sys.path.insert(0, str(pathlib.Path(__file__).parent.parent / "docker"))
import providers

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

    def __call__(self, argv, env=None, **kw):
        args = argv[1:]
        self.calls.append(args)
        self.envs.append(env)
        out, code = "", 0
        if args[:2] == ["ps", "-aq"]:
            out = "\n".join(self.containers)
        elif args[0] == "info":
            out = self.engine_id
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
        return bridge.Docker("/app/runner", machine, run=engine, keeper="../docker/providers.py"), engine

    def test_a_job_container_is_locked_down(self):
        host, engine = self.host()
        created = bridge.reconcile(PC, host, FakeGitHub({}), now=NOW, rand=names())
        self.assertEqual(len(created), 2)
        run = engine.named("run")[0]
        line = " ".join(run)
        for flag in ("--cap-drop ALL", "--security-opt no-new-privileges", "--memory 3072m", "--cpus 2",
                     "--network jumpstart-runners", "jumpstart-runner /home/runner/run.sh"):
            self.assertIn(flag, line)
        for never in ("-v", "--volume", "--privileged", "docker.sock"):
            self.assertNotIn(never, line.replace("--device", ""))
        # Terraform's providers are all it shares with other jobs, and it can't write there.
        self.assertEqual([run[i + 1] for i, a in enumerate(run) if a == "--mount"],
                         ["type=volume,src=jumpstart-providers,dst=/opt/terraform-providers,readonly"])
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

    def test_providers_a_job_used_are_kept_for_the_next(self):
        host, engine = self.host(container("jumpstart-pc-aaaaaaaa", 40, "exited"))
        engine.diff = "\n".join([
            "A /home/runner/_work/jumpstart/jumpstart/infra/logs/.terraform/providers/registry.terraform.io/hashicorp/aws/6.75.0/linux_amd64",
            "A /home/runner/.terraform.d/plugin-cache/registry.terraform.io/hashicorp/aws/6.75.0/linux_amd64",
            "A /tmp/registry.terraform.io/hashicorp/aws/6.75.0/linux_amd64/terraform-provider-aws",
            "A /tmp/registry.terraform.io/hashicorp/$(id)/1.0.0/linux_amd64",
            "A /tmp/elsewhere.example/hashicorp/aws/6.75.0/linux_amd64"])
        host.keep_providers(now=NOW)
        self.assertEqual(engine.named("run"), [])
        host.delete_vm("jumpstart-pc-aaaaaaaa")
        for later in (0, 5, 3600):
            host.keep_providers(now=NOW + later)
        run, = engine.named("run")
        self.assertIn("PROVIDERS=hashicorp/aws/6.75.0", run)
        self.assertIn("ARCH=amd64", run)
        self.assertIn("type=volume,src=jumpstart-providers,dst=/opt/terraform-providers", run)
        host.keep_providers(now=NOW + 90000)   # once a day, so one still in use isn't deleted
        self.assertEqual(len(engine.named("run")), 2)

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


class Providers(unittest.TestCase):
    """What fills the volume of Terraform's providers (../docker/providers.py)."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = pathlib.Path(folder.name)
        packed = io.BytesIO()
        with zipfile.ZipFile(packed, "w") as z:
            z.writestr("terraform-provider-aws", "binary")
        self.zip = packed.getvalue()

    def add(self, sha=None, url="https://releases.example/aws.zip"):
        def opener(asked, timeout):
            self.assertEqual(asked, "https://registry.terraform.io/v1/providers/hashicorp/aws/6.75.0/download/linux/amd64")
            return io.BytesIO(json.dumps({"download_url": url, "shasum": sha or hashlib.sha256(self.zip).hexdigest()}).encode())

        def download(asked, file):
            file.write(self.zip)
            return hashlib.sha256(self.zip).hexdigest()
        return providers.add(self.root, "hashicorp/aws/6.75.0", "amd64", opener, download)

    def test_a_provider_is_added_once_and_deleted_when_unused(self):
        self.assertTrue(self.add())
        target = self.root / "registry.terraform.io/hashicorp/aws/6.75.0/linux_amd64"
        self.assertEqual((target / "terraform-provider-aws").read_text(), "binary")
        self.assertFalse(self.add())
        self.assertEqual([p.name for p in self.root.iterdir()], ["registry.terraform.io"])
        providers.prune(self.root, time.time())
        self.assertTrue(target.exists())
        providers.prune(self.root, time.time() + providers.KEEP + 60)
        self.assertFalse(target.exists())

    def test_a_download_that_does_not_match_is_never_seen_by_jobs(self):
        self.assertRaises(ValueError, self.add, sha="0" * 64)
        self.assertRaises(ValueError, self.add, url="http://releases.example/aws.zip")
        self.assertFalse((self.root / "registry.terraform.io").exists())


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
        args = argparse.Namespace(config=None, host="docker", org="acme", app=1, installation=2, machine="mac",
                                  pool=[bridge.docker_pool("pc:idle=1,max=2")])
        cfg = bridge.settings(args)
        self.assertEqual((cfg["github_org"], cfg["github_app_id"], cfg["github_app_installation_id"], cfg["machine"]), ("acme", 1, 2, "mac"))
        self.assertEqual(bridge.pools_for(cfg, "docker")[0]["pc"]["label"], "jumpstart-pc")
        args.org = None
        self.assertRaises(SystemExit, bridge.settings, args)


class GitHubErrors(unittest.TestCase):
    def test_delete_runner(self):
        g = bridge.GitHub("acme", 1, 2, "key")
        for code, want in ((422, False), (404, True)):
            def call(*a, code=code, **kw):
                raise urllib.error.HTTPError("u", code, "m", {}, io.BytesIO())
            g._call = call
            self.assertEqual(g.delete_runner(5), want)


if __name__ == "__main__":
    unittest.main()
