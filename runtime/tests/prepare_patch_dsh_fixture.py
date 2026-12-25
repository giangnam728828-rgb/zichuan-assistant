#!/usr/bin/env python3
"""Fetch one upstream patch fixture from its exact lockfile entry and verify both pins."""
from __future__ import annotations

import argparse
import base64
import hashlib
import hmac
import json
from pathlib import Path
import tarfile
import tempfile
from urllib.parse import urlsplit
from urllib.request import Request, urlopen


ROOT = Path(__file__).resolve().parents[2]
LOCK = ROOT / "runtime/locks/dsh-0.2.2-rc.1/package-lock.json"
PATCH_PINS = ROOT / "runtime/patches/pins.json"
PACKAGE_KEY = "node_modules/@deepseek-ai/dsh-fs-local"
MEMBER = "package/lib/index.js"
MAX_ARCHIVE_BYTES = 128 * 1024 * 1024
MAX_SOURCE_BYTES = 16 * 1024 * 1024


def prepare(destination: Path) -> dict:
    lock = json.loads(LOCK.read_text(encoding="utf-8"))
    package = lock["packages"][PACKAGE_KEY]
    resolved = package["resolved"]
    parsed = urlsplit(resolved)
    if parsed.scheme != "https" or parsed.hostname != "registry.npmmirror.com" or parsed.username or parsed.password:
        raise ValueError("locked package URL is outside the approved HTTPS registry host")
    sri = package["integrity"]
    if not sri.startswith("sha512-"):
        raise ValueError("the locked package must use a sha512 SRI digest")
    expected_sri = sri.removeprefix("sha512-")
    request = Request(resolved, headers={"User-Agent": "zichuan-phase0-pr2-fixture/1"})
    with urlopen(request, timeout=45) as response:
        # npm registries commonly redirect immutable tarballs to HTTPS CDNs.
        # The initial URL remains lockfile-pinned; the downloaded bytes must
        # still pass both the lockfile SRI and the per-file patch SHA-256 pin.
        final = urlsplit(response.geturl())
        if final.scheme != "https" or not final.hostname or final.username or final.password or final.fragment:
            raise ValueError("package download redirected to an invalid non-HTTPS URL")
        redirect_host = final.hostname
        archive_bytes = response.read(MAX_ARCHIVE_BYTES + 1)
    if len(archive_bytes) > MAX_ARCHIVE_BYTES:
        raise ValueError("locked package archive exceeds the size limit")
    actual_sri = base64.b64encode(hashlib.sha512(archive_bytes).digest()).decode("ascii")
    if not hmac.compare_digest(actual_sri, expected_sri):
        raise ValueError("downloaded package bytes do not match package-lock.json SRI")

    with tempfile.NamedTemporaryFile(prefix="dsh-fs-local-", suffix=".tgz") as temporary:
        temporary.write(archive_bytes)
        temporary.flush()
        with tarfile.open(temporary.name, mode="r:gz") as archive:
            matches = [item for item in archive.getmembers() if item.name == MEMBER]
            if len(matches) != 1 or not matches[0].isfile() or matches[0].issym() or matches[0].islnk():
                raise ValueError("package archive does not contain exactly one regular " + MEMBER)
            member = matches[0]
            if member.size > MAX_SOURCE_BYTES:
                raise ValueError("patch fixture source exceeds the size limit")
            source = archive.extractfile(member)
            if source is None:
                raise ValueError("cannot read locked patch fixture source")
            content = source.read(MAX_SOURCE_BYTES + 1)
            if len(content) != member.size or len(content) > MAX_SOURCE_BYTES:
                raise ValueError("patch fixture source size mismatch")

    pins = json.loads(PATCH_PINS.read_text(encoding="utf-8"))
    patch = pins["patches"]["fs-create-exclusive.diff"]["0.2.2-rc.1"][
        "node_modules/@deepseek-ai/dsh-fs-local/lib/index.js"
    ]
    actual_source_sha = hashlib.sha256(content).hexdigest()
    if not hmac.compare_digest(actual_source_sha, patch["before"]):
        raise ValueError("unpatched source does not match fs-create-exclusive.diff before pin")
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.write_bytes(content)
    return {
        "package": PACKAGE_KEY,
        "version": package["version"],
        "resolved": resolved,
        "integrity": sri,
        "member": MEMBER,
        "source_sha256": actual_source_sha,
        "bytes": len(content),
        "destination": str(destination),\n        "redirect_host": redirect_host,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    try:
        result = prepare(args.destination.resolve())
    except Exception as error:
        parser.exit(1, "prepare_patch_dsh_fixture: " + str(error) + "\n")
    print(json.dumps(result, ensure_ascii=False, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
