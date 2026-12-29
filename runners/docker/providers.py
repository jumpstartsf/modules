"""Keeps Terraform's providers in this machine's shared volume, so jobs don't
each download them (README.md, "Terraform's providers").

The controller runs this in a container of its own, the only one that can write
to the volume. Jobs mount it read-only. PROVIDERS lists what jobs used, like
"hashicorp/aws/6.75.0". Each one missing is downloaded from Terraform's registry
and checked against the registry's checksum. One no job has used for KEEP is
deleted. The folders are laid out as Terraform's filesystem_mirror expects.
"""
import hashlib
import json
import os
import pathlib
import shutil
import sys
import time
import urllib.request
import zipfile

HOST = "registry.terraform.io"
KEEP = 30 * 86400
FREE = 5 * 2**30   # never fill the machine's disk: stop below this much free space


def fetch(url, file):
    """Downloads url into file, and gives its SHA-256."""
    digest = hashlib.sha256()
    with urllib.request.urlopen(url, timeout=60) as r:
        while chunk := r.read(1 << 20):
            digest.update(chunk)
            file.write(chunk)
    return digest.hexdigest()


def add(root, name, arch, opener=urllib.request.urlopen, download=fetch):
    kind, version = name.rsplit("/", 1)
    target = root / HOST / kind / version / f"linux_{arch}"
    if target.is_dir():
        os.utime(target)
        return False
    with opener(f"https://{HOST}/v1/providers/{kind}/{version}/download/linux/{arch}", timeout=60) as r:
        found = json.load(r)
    if not found["download_url"].startswith("https://"):
        raise ValueError("the download isn't over HTTPS")
    # Jobs see a provider only once it is whole: it is moved into place last.
    work = root / ".new"
    shutil.rmtree(work, ignore_errors=True)
    (work / "files").mkdir(parents=True)
    with open(work / "provider.zip", "w+b") as f:
        if download(found["download_url"], f) != found["shasum"]:
            raise ValueError("the download doesn't match the registry's checksum")
        with zipfile.ZipFile(f) as z:
            z.extractall(work / "files")   # never outside the folder
    for file in (work / "files").iterdir():
        file.chmod(0o755)
    target.parent.mkdir(parents=True, exist_ok=True)
    (work / "files").rename(target)
    os.utime(target)
    shutil.rmtree(work)
    return True


def prune(root, now):
    for target in (root / HOST).glob("*/*/*/linux_*"):
        if now - target.stat().st_mtime > KEEP:
            shutil.rmtree(target)
            print("delete", target.relative_to(root), flush=True)


def main():
    root, failed = pathlib.Path(sys.argv[1]), 0
    prune(root, time.time())
    for name in os.environ["PROVIDERS"].split():
        if shutil.disk_usage(root).free < FREE:
            sys.exit("Less than 5 GB of disk is free, so no more providers are kept.")
        try:
            if add(root, name, os.environ["ARCH"]):
                print("add", name, flush=True)
        except (OSError, KeyError, ValueError, zipfile.BadZipFile) as e:
            print(f"skip {name}: {e}", flush=True)
            failed = 1
    sys.exit(failed)


if __name__ == "__main__":
    main()
