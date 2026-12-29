"""Read-only re-assembly check for split UTF-8 evidence parts.
Run inside delivery or extracted tree: python3 -I 01-index/reassemble-parts.py. No files written."""
from pathlib import Path as P
import hashlib, json
R=P(__file__).resolve().parent.parent
d=json.loads((R/"01-index/split-index.json").read_text(encoding="utf-8"))
fail=0
for e in d["entries"]:
    data=b"".join((R/p["path"]).read_bytes() for p in e["parts"])
    ok=len(data)==e["original_bytes"] and hashlib.sha256(data).hexdigest()==e["original_sha256"]
    print(("OK " if ok else "FAIL ")+e["original_path"],len(data),len(e["parts"]))
    fail+=not ok
assert not fail
