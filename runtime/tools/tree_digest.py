#!/usr/bin/env python3
"""SHA-256 of a rootfs subtree, ignoring paths an engine upgrade may replace.

    python3 tree_digest.py <root> [--exclude opt/dsh ...]

Prints one digest. The caller compares before/after so a compatibility upgrade
can prove /usr, /var/lib/dpkg, /opt/python and /root did not move.
"""
import argparse
import hashlib
import os
import sys


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("root")
    parser.add_argument("--exclude", action="append", default=[])
    args = parser.parse_args()
    excluded = [item.strip("/") for item in args.exclude]
    root = os.path.abspath(args.root)
    digest = hashlib.sha256()
    for current, dirs, files in os.walk(root):
        dirs.sort()
        relative_dir = os.path.relpath(current, root).replace(os.sep, "/")
        if relative_dir == ".":
            relative_dir = ""
        for name in sorted(files):
            relative = (relative_dir + "/" + name).lstrip("/")
            if any(relative == item or relative.startswith(item + "/") for item in excluded):
                continue
            path = os.path.join(current, name)
            digest.update(b"F " + relative.encode() + b"\0")
            if os.path.islink(path):
                digest.update(b"L " + os.readlink(path).encode() + b"\0")
                continue
            with open(path, "rb") as source:
                while True:
                    block = source.read(1 << 20)
                    if not block:
                        break
                    digest.update(block)
    print(digest.hexdigest())


if __name__ == "__main__":
    sys.exit(main())
