"""Keeps what jobs would otherwise each download in this machine's shared volume
(README.md, "What jobs share"): Terraform and its providers, Node and actions.

The controller runs this in a container of its own, the only one that can write
to the volume. Jobs mount it read-only. WANTED lists what jobs used, like
"provider/hashicorp/aws/6.75.0". Each one missing is downloaded from where it is
published, and checked against the checksum published there. One no job has used
for KEEP is deleted. Node counts as used only when a job downloaded it, and the
controller stops offering it a day before it goes (START in ../onprem/bridge.py).
"""
import hashlib
import json
import os
import pathlib
import shutil
import sys
import tarfile
import time
import urllib.request
import zipfile

KEEP = 31 * 86400
MAX = 5 * 10**9    # the volume never holds more than this
ROOM = 12 * 10**8   # kept free for the next download, unpacked (the AWS provider is the largest)
IN_USE = 2 * 86400   # a running job may still use one renewed since
FREE = 5 * 2**30   # never fill the machine's disk: stop below this much free space


def fetch(url, file=None, sha256=None):
    """Downloads url, into file when there is one, and checks it."""
    if not url.startswith("https://"):
        raise ValueError(f"{url} isn't over HTTPS")
    digest, parts = hashlib.sha256(), []
    with urllib.request.urlopen(url, timeout=60) as r:
        while chunk := r.read(1 << 20):
            digest.update(chunk)
            file.write(chunk) if file else parts.append(chunk)
    if sha256 and digest.hexdigest() != sha256:
        raise ValueError("the download doesn't match its published checksum")
    if file:
        file.seek(0)
    return b"".join(parts)


def listed(sums, name):
    """A file's checksum in a published SHA256SUMS."""
    return next(line.split()[0] for line in sums.decode().splitlines() if line.split()[1:] == [name])


def provider(work, name, arch, get):
    """In Terraform's filesystem_mirror layout."""
    kind, version = name.rsplit("/", 1)
    found = json.loads(get(f"https://registry.terraform.io/v1/providers/{kind}/{version}/download/linux/{arch}"))
    with open(work / "zip", "w+b") as f:
        get(found["download_url"], f, found["shasum"])
        zipfile.ZipFile(f).extractall(work / "new")   # never outside the folder
    for file in (work / "new").iterdir():
        file.chmod(0o755)


def terraform(work, version, arch, get):
    base, name = f"https://releases.hashicorp.com/terraform/{version}/", f"terraform_{version}_linux_{arch}.zip"
    with open(work / "zip", "w+b") as f:
        get(base + name, f, listed(get(f"{base}terraform_{version}_SHA256SUMS"), name))
        zipfile.ZipFile(f).extract("terraform", work / "new")
    (work / "new/terraform").chmod(0o755)


def node(work, version, arch, get):
    """In the layout of the runner's tool cache, where setup-node looks first."""
    arch = {"amd64": "x64"}.get(arch, arch)
    base, name = f"https://nodejs.org/dist/v{version}/", f"node-v{version}-linux-{arch}"
    with open(work / "tar", "w+b") as f:
        get(f"{base}{name}.tar.gz", f, listed(get(f"{base}SHASUMS256.txt"), f"{name}.tar.gz"))
        with tarfile.open(fileobj=f) as t:
            t.extractall(work, filter="data")
    (work / "new").mkdir()
    (work / name).rename(work / "new" / arch)
    (work / "new" / f"{arch}.complete").touch()


def action(work, name, arch, get):
    """As the runner's own archive cache expects. The commit is in the address, so it never changes."""
    repo, commit = name.rsplit("/", 1)
    with open(work / "new", "wb+") as f:
        get(f"https://codeload.github.com/{repo}/tar.gz/{commit}", f)


# What each is, and where it goes.
KINDS = {
    "provider": (provider, lambda name, arch: f"providers/registry.terraform.io/{name}/linux_{arch}"),
    "terraform": (terraform, lambda name, arch: f"terraform/{name}"),
    "node": (node, lambda name, arch: f"node/{name}"),
    "action": (action, lambda name, arch: "actions/{}_{}/{}.tar.gz".format(*name.split("/"))),
}
PLACES = ("providers/*/*/*/*/linux_*", "terraform/*", "node/*", "actions/*/*.tar.gz")


def find(root, wanted, arch):
    kind, name = wanted.split("/", 1)
    make, place = KINDS[kind]
    return make, name, root / place(name, arch)


def add(root, wanted, arch, get=fetch):
    make, name, target = find(root, wanted, arch)
    # Jobs see it only once it is whole: it is moved into place last.
    work = root / ".new"
    shutil.rmtree(work, ignore_errors=True)
    work.mkdir()
    make(work, name, arch, get)
    target.parent.mkdir(parents=True, exist_ok=True)
    (work / "new").rename(target)
    os.utime(target)
    shutil.rmtree(work)


def delete(root, target):
    shutil.rmtree(target) if target.is_dir() else target.unlink()
    print("delete", target.relative_to(root), flush=True)


def prune(root, now):
    for target in [t for place in PLACES for t in root.glob(place)]:
        if now - target.stat().st_mtime > KEEP:
            delete(root, target)


def size(path):
    return sum(f.lstat().st_size for f in ([path] if path.is_file() else path.rglob("*")) if not f.is_dir())


def make_room(root, now):
    """Deletes what went unused longest until one more fits. False when it can't."""
    left = size(root) + ROOM - MAX
    # Node's age says when it was downloaded, not when a job last used it.
    for target in sorted((t for place in PLACES if place != "node/*" for t in root.glob(place)), key=lambda t: t.stat().st_mtime):
        if left <= 0 or now - target.stat().st_mtime < IN_USE:
            break
        left -= size(target)
        delete(root, target)
    return left <= 0


def main():
    sys.exit(fill(pathlib.Path(sys.argv[1]), os.environ["WANTED"].split(), os.environ["ARCH"]))


def fill(root, used, arch, get=fetch):
    """Returns 1 when some of it couldn't be kept."""
    failed, missing = 0, []
    shutil.rmtree(root / ".new", ignore_errors=True)   # from one that was stopped
    for wanted in used:
        target = find(root, wanted, arch)[2]
        os.utime(target) if target.exists() else missing.append(wanted)
    for wanted in missing:
        if shutil.disk_usage(root).free < FREE:
            print("Less than 5 GB of disk is free, so nothing more is kept.", flush=True)
            failed = 1
            break
        if not make_room(root, time.time()):
            print("The volume is full of what jobs used in the last two days, so nothing more is kept.", flush=True)
            failed = 1
            break
        try:
            add(root, wanted, arch, get)
            print("add", wanted, flush=True)
        except (OSError, KeyError, ValueError, StopIteration, tarfile.TarError, zipfile.BadZipFile) as e:
            print(f"skip {wanted}: {e!r}", flush=True)
            failed = 1
    shutil.rmtree(root / ".new", ignore_errors=True)
    prune(root, time.time())
    return failed


if __name__ == "__main__":
    main()
