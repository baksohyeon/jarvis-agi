#!/usr/bin/env python3
"""Reads manifest.json, the one list of what this repository downloads.

manifest.py files GROUP     lines of: dest sha256 size url
manifest.py models GROUP    lines of: repo revision size file...
manifest.py verify REPO     checks the downloaded snapshot; a file that differs is removed, so the next run downloads it again
"""
import hashlib, json, os, sys

PATH = os.path.join(os.path.dirname(os.path.dirname(os.path.realpath(__file__))), "manifest.json")
HUB = os.path.expanduser(os.environ.get("HF_HUB_CACHE") or os.path.join(os.environ.get("HF_HOME") or "~/.cache/huggingface", "hub"))


def read(path=PATH):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def digest(path):
    found = hashlib.sha256()
    with open(path, "rb") as f:
        while block := f.read(1 << 20):
            found.update(block)
    return found.hexdigest()


def label(size):
    for unit, step in (("GB", 10**9), ("MB", 10**6)):
        if size >= step:
            return "%.*f%s" % (unit == "GB", size / step, unit)
    return "%dKB" % max(1, round(size / 1000))


def snapshot(repo):
    return os.path.join(HUB, "models--" + repo.replace("/", "--"), "snapshots", read()["models"][repo]["revision"])


def verify(repo):
    bad = []
    for entry in read()["models"][repo]["files"]:
        path = os.path.join(snapshot(repo), entry["path"])
        if not os.path.isfile(path):
            bad.append(entry["path"])
        elif digest(path) != entry["sha256"]:
            bad.append(entry["path"])
            os.remove(os.path.realpath(path))
            if os.path.lexists(path):
                os.remove(path)
    return bad


def main(given):
    command, name = given
    if command == "files":
        for entry in read()["files"].values():
            if entry["group"] == name:
                print(entry["dest"], entry["sha256"], label(entry["size"]), entry["url"])
    elif command == "models":
        for repo, model in read()["models"].items():
            if model["group"] == name:
                print(repo, model["revision"], label(sum(f["size"] for f in model["files"])), *(f["path"] for f in model["files"]))
    elif command == "verify":
        bad = verify(name)
        if bad:
            sys.exit("manifest.json과 다른 파일: %s" % ", ".join(bad))
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
