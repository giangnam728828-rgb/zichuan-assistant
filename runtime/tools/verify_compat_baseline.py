#!/usr/bin/env python3
"""Verify the reviewed base transition against the APK users actually installed.

The point is to never trust a hand-written manifest: this reads the published
2.3.0 APK, extracts its real runtime manifest and its real
/opt/python/bin/python3, and refuses a release whose transition record or new
runtime does not describe that system exactly.

    python3 runtime/tools/verify_compat_baseline.py \
        --new-manifest runtime/out/arm64-v8a/assets/runtime/manifest.json

Exit status 1 means: do not publish. Every mismatch names the field.
"""
import argparse
import hashlib
import json
import lzma
import os
import posixpath
import sys
import tarfile
import tempfile
import urllib.request
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)


def fail(message):
    print("compatibility baseline: " + message, file=sys.stderr)
    raise SystemExit(1)


def load(path):
    try:
        with open(path, "rb") as source:
            return json.load(source)
    except (OSError, ValueError) as exc:
        fail("cannot read %s: %s" % (path, exc))


def sha256_file(path):
    digest = hashlib.sha256()
    with open(path, "rb") as source:
        while True:
            block = source.read(1 << 20)
            if not block:
                break
            digest.update(block)
    return digest.hexdigest()


def download(url, dest):
    # release-assets.githubusercontent.com intermittently answers 502; a release
    # must not hinge on one attempt, but it must not skip the check either.
    import time
    for attempt in range(5):
        print("downloading %s (attempt %d)" % (url, attempt + 1), file=sys.stderr)
        try:
            request = urllib.request.Request(url, headers={"User-Agent": "dsh-app-compat-check"})
            with urllib.request.urlopen(request, timeout=120) as response, open(dest + ".part", "wb") as out:
                while True:
                    block = response.read(1 << 20)
                    if not block:
                        break
                    out.write(block)
            os.replace(dest + ".part", dest)
            return
        except Exception as exc:  # noqa: BLE001 - any transport failure is retried
            print("download failed: %s" % exc, file=sys.stderr)
            if os.path.exists(dest + ".part"):
                os.remove(dest + ".part")
            if attempt == 4:
                raise SystemExit(1)
            time.sleep(5 * (attempt + 1))


def resolve(links, path):
    """Resolve tar symlinks the way the rootfs does, without leaving the tree."""
    for _ in range(40):
        if path in links:
            target = links[path]
            path = (posixpath.normpath(posixpath.join(posixpath.dirname(path), target))
                    if not target.startswith("/") else posixpath.normpath(target.lstrip("/")))
            if path.startswith(".."):
                fail("symlink escapes the rootfs: " + path)
            continue
        return path
    fail("too many symlinks resolving " + path)


def read_rootfs(archive, wanted):
    """Stream the published rootfs once and return the requested files.

    os-release and python3 are symlinks in Ubuntu and python-build-standalone;
    their targets have to be kept too, or the resolver has nothing to return.
    """
    found, links = {}, {}

    def needed(name):
        return (name in wanted or name == "usr/lib/os-release"
                or name.startswith("opt/python/bin/python3"))

    with tarfile.open(archive, "r|xz") as tar:
        for member in tar:
            name = member.name[2:] if member.name.startswith("./") else member.name
            if member.issym():
                links[name] = member.linkname
                continue
            if not member.isfile() or not needed(name):
                continue
            found[name] = tar.extractfile(member).read()
            if all(resolve(links, path) in found for path in wanted):
                break
    return {path: found[resolve(links, path)] for path in wanted}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--baseline", default=os.path.join(ROOT, "compatibility", "baseline-release.json"))
    parser.add_argument("--transitions", default=os.path.join(ROOT, "compatibility", "approved-base-transitions.json"))
    parser.add_argument("--new-manifest", required=True)
    parser.add_argument("--apk", help="already downloaded baseline APK")
    parser.add_argument("--cache", default=os.path.join(ROOT, ".cache", "compatibility"))
    parser.add_argument("--abi", default="arm64-v8a")
    args = parser.parse_args()

    baseline = load(args.baseline)
    transitions = load(args.transitions)
    new = load(args.new_manifest)

    apk = args.apk
    if not apk:
        os.makedirs(args.cache, exist_ok=True)
        apk = os.path.join(args.cache, os.path.basename(baseline["apk"]["url"]))
        if not os.path.isfile(apk):
            download(baseline["apk"]["url"], apk)
    actual_apk_sha = sha256_file(apk)
    if actual_apk_sha != baseline["apk"]["sha256"]:
        fail("baseline APK SHA-256 is %s, expected %s" % (actual_apk_sha, baseline["apk"]["sha256"]))

    with zipfile.ZipFile(apk) as archive:
        try:
            old = json.loads(archive.read(baseline["apk"]["manifestEntry"]))
        except KeyError:
            fail("baseline APK has no " + baseline["apk"]["manifestEntry"])

    old_upgrade = old.get("upgrade") or {}
    old_base = old_upgrade.get("baseId")
    if old_base != baseline["baseId"]:
        fail("2.3.0 APK baseId is %s, baseline says %s" % (old_base, baseline["baseId"]))
    if old.get("abi") != args.abi:
        fail("2.3.0 APK ABI is %s, expected %s" % (old.get("abi"), args.abi))

    with tempfile.TemporaryDirectory() as work:
        rootfs = os.path.join(work, "rootfs.tar.xz")
        with zipfile.ZipFile(apk) as archive, archive.open(baseline["apk"]["rootfsEntry"]) as source, \
                open(rootfs, "wb") as out:
            while True:
                block = source.read(1 << 20)
                if not block:
                    break
                out.write(block)
        files = read_rootfs(rootfs, ["etc/os-release", "opt/python/bin/python3"])
        release = files["etc/os-release"].decode()
        old_python = hashlib.sha256(files["opt/python/bin/python3"]).hexdigest()

    os_release = {}
    for key in ("ID", "VERSION_ID"):
        values = [row.split("=", 1)[1].strip().strip("\"'")
                  for row in release.splitlines() if row.startswith(key + "=")]
        if len(values) != 1:
            fail("2.3.0 os-release needs exactly one " + key)
        os_release[key] = values[0]
    if os_release != baseline["osRelease"]:
        fail("2.3.0 os-release is %s, baseline says %s" % (os_release, baseline["osRelease"]))
    if old_python != baseline["python3Sha256"]:
        fail("2.3.0 python3 is %s, baseline says %s" % (old_python, baseline["python3Sha256"]))

    rows = [row for row in transitions.get("transitions", [])
            if row.get("abi") == args.abi and row.get("fromBaseId") == old_base]
    if len(rows) != 1:
        fail("approved-base-transitions.json has %d records from %s on %s" % (len(rows), old_base, args.abi))
    transition = rows[0]
    if transition["toBaseId"] != (new.get("upgrade") or {}).get("baseId"):
        fail("transition toBaseId %s != new manifest baseId %s"
             % (transition["toBaseId"], (new.get("upgrade") or {}).get("baseId")))
    if transition["osRelease"] != os_release:
        fail("transition osRelease %s != 2.3.0 %s" % (transition["osRelease"], os_release))
    if transition["python3Sha256"] != old_python:
        fail("transition python3Sha256 %s != 2.3.0 %s" % (transition["python3Sha256"], old_python))
    if (new.get("abi") or "") != args.abi:
        fail("new manifest ABI is %s, expected %s" % (new.get("abi"), args.abi))
    new_base = new.get("baseCompatibility") or {}
    if new_base.get("osRelease") != os_release:
        fail("new baseCompatibility osRelease %s != 2.3.0 %s" % (new_base.get("osRelease"), os_release))
    if new_base.get("python3Sha256") != old_python:
        fail("new baseCompatibility python3 %s != 2.3.0 %s" % (new_base.get("python3Sha256"), old_python))
    approved = (new.get("upgrade") or {}).get("compatibleFromBaseIds") or []
    if old_base not in approved:
        fail("new manifest does not approve %s (has %s)" % (old_base, approved))

    print("compatibility baseline OK")
    print("  apk            %s (%s)" % (baseline["version"], actual_apk_sha[:16] + "..."))
    print("  fromBaseId     " + old_base)
    print("  toBaseId       " + transition["toBaseId"])
    print("  abi            " + args.abi)
    print("  osRelease      %s %s" % (os_release["ID"], os_release["VERSION_ID"]))
    print("  python3        " + old_python)
    print("  new python3    " + new_base["python3Sha256"])


if __name__ == "__main__":
    main()
