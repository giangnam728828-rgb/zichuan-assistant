# `verify-raw.py` dependency notes

`04-build-and-transform/verify-raw.py` is the original script bytes from the source evidence ZIP; do not edit it. It is a read-only checker for the **supplemental raw package**, not a build or test command.

It imports DSH-hosted Python modules beyond a plain Python standard library: `pathlib`, `hashlib`, `zipfile`, `lzma`, `tarfile`, `argparse` (DSH names used in the original script) plus `os`, `re`, `base64`, `csv`, `json`, `sys`. Run it in the existing DSH Python environment, not an arbitrary Python without these modules. It uses `--rootfs` only when the caller separately has the original compressed rootfs archive; without that option the full XZ/TAR-level digest cannot be recomputed from the selected members.

In this execution environment it was actually run read-only as `python3 -IB extracted/verify-raw.py original.zip --rootfs <original-rootfs-arm64-v8a.tar.xz>` and returned exit 0; its six output lines are preserved in `05-verification/verify-raw.stdout.txt`. No archive was extracted by that command and no product code was executed. The full stream check against the external XZ is a current check; it is not an Android device test or T2 Python baseline.
