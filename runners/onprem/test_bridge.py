"""Unit tests for bridge.py's reconcile pass, with fake Orchard and GitHub.

  python3 -m unittest test_bridge.py
"""
import itertools
import unittest
from datetime import datetime, timezone

import bridge

NOW = datetime(2026, 12, 16, 12, 0, tzinfo=timezone.utc).timestamp()


def at(seconds_ago):
    return datetime.fromtimestamp(NOW - seconds_ago, timezone.utc).isoformat().replace("+00:00", "Z")


class FakeOrchard:
    def __init__(self, vms):
        self._vms = {vm["name"]: vm for vm in vms}
        self.created, self.deleted = [], []

    def vms(self):
        return list(self._vms.values())

    def create_vm(self, spec):
        self.created.append(spec)
        self._vms[spec["name"]] = {"name": spec["name"], "createdAt": at(0), "status": "pending"}

    def delete_vm(self, name):
        self.deleted.append(name)
        self._vms.pop(name, None)


class FakeGitHub:
    def __init__(self, runners):
        self._runners = runners
        self.deleted, self.jit = [], []

    def runners(self):
        return dict(self._runners)

    def jit_config(self, name, label):
        self.jit.append((name, label))
        return "jit-" + name

    def delete_runner(self, runner_id):
        self.deleted.append(runner_id)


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
        created = bridge.reconcile(CFG, o, g, now=NOW, rand=names())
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
        bridge.reconcile({"pools": {"mac": CFG["pools"]["mac"]}}, o, g, now=NOW, rand=names())
        self.assertEqual(o.deleted, ["jumpstart-mac-aaaaaaaa"])
        self.assertEqual(len(o.created), 1)

    def test_busy_runner_counts_against_max_not_idle(self):
        o = FakeOrchard([
            {"name": "jumpstart-mac-aaaaaaaa", "createdAt": at(1200), "status": "running"},
        ])
        g = FakeGitHub({"jumpstart-mac-aaaaaaaa": {"id": 1, "status": "online", "busy": True}})
        bridge.reconcile({"pools": {"mac": CFG["pools"]["mac"]}}, o, g, now=NOW, rand=names())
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
        bridge.reconcile({"pools": {"mac": CFG["pools"]["mac"]}}, o, g, now=NOW, rand=names())
        self.assertEqual(o.created, [])

    def test_booting_vm_is_left_alone(self):
        o = FakeOrchard([{"name": "jumpstart-mac-aaaaaaaa", "createdAt": at(60), "status": "pending"}])
        g = FakeGitHub({"jumpstart-mac-aaaaaaaa": {"id": 1, "status": "offline", "busy": False}})
        bridge.reconcile({"pools": {"mac": CFG["pools"]["mac"]}}, o, g, now=NOW, rand=names())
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
        bridge.reconcile({"pools": {"mac": CFG["pools"]["mac"]}}, o, g, now=NOW, rand=names())
        self.assertEqual(sorted(o.deleted), ["jumpstart-mac-aaaaaaaa", "jumpstart-mac-bbbbbbbb"])
        self.assertEqual(sorted(g.deleted), [1, 2])

    def test_orphan_runner_and_unknown_pool(self):
        o = FakeOrchard([{"name": "jumpstart-gone-aaaaaaaa", "createdAt": at(30), "status": "running"}])
        g = FakeGitHub({"jumpstart-mac-cccccccc": {"id": 7, "status": "offline", "busy": False}})
        bridge.reconcile({"pools": {"mac": dict(CFG["pools"]["mac"], idle=0)}}, o, g, now=NOW, rand=names())
        self.assertEqual(o.deleted, ["jumpstart-gone-aaaaaaaa"])
        self.assertEqual(g.deleted, [7])

    def test_startup_script_checks_the_runner_checksum(self):
        s = bridge.startup_script("macos")
        self.assertIn("BEGIN SHA osx-arm64", s)
        self.assertIn('--jitconfig "$JUMPSTART_JIT_CONFIG"', s)


if __name__ == "__main__":
    unittest.main()
