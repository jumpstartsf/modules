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


def add(root, wanted, arch, get=fetch):
    kind, name = wanted.split("/", 1)
    make, place = KINDS[kind]
    target = root / place(name, arch)
    if target.exists():
        os.utime(target)
        return False
    # Jobs see it only once it is whole: it is moved into place last.
    work = root / ".new"
    shutil.rmtree(work, ignore_errors=True)
    work.mkdir()
    make(work, name, arch, get)
    target.parent.mkdir(parents=True, exist_ok=True)
    (work / "new").rename(target)
    os.utime(target)
    shutil.rmtree(work)
    return True


def prune(root, now):
    for target in [t for place in PLACES for t in root.glob(place)]:
        if now - target.stat().st_mtime > KEEP:
            shutil.rmtree(target) if target.is_dir() else target.unlink()
            print("delete", target.relative_to(root), flush=True)


def main():
    root, failed = pathlib.Path(sys.argv[1]), 0
    for wanted in os.environ["WANTED"].split():
        if shutil.disk_usage(root).free < FREE:
            print("Less than 5 GB of disk is free, so nothing more is kept.", flush=True)
            failed = 1
            break
        try:
            if add(root, wanted, os.environ["ARCH"]):
                print("add", wanted, flush=True)
        except (OSError, KeyError, ValueError, StopIteration, tarfile.TarError, zipfile.BadZipFile) as e:
            print(f"skip {wanted}: {e!r}", flush=True)
            failed = 1
    prune(root, time.time())
    sys.exit(failed)


if __name__ == "__main__":
    main()
