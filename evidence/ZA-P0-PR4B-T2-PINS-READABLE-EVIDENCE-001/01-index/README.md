# Evidence read-through index

This directory is the reading guide for `evidence/ZA-P0-PR4B-T2-PINS-READABLE-EVIDENCE-001/`. The source is the original evidence ZIP at commit `431f86b811e060bfb91e8fc8b103a0e5d53af64d`, bytes 16,254,941, SHA-256 `68550207434a9fdc5ea7786d62e2b107531c52dfee21c1b43dd558a6d2754d53`. It was downloaded, CRC-checked and fully extracted without changing any member. The ZIP is not in this directory; its parent commit retains it unchanged.

## How to navigate

1. Read `00-original-archive/archive-identity.json` and `archive-members.csv` for the original identity, size, Git blob, CRC32, SHA-256 and extraction result of all 616 members.
2. Start here with `evidence-index.csv` / `.json`. It has **616** rows (one for every original ZIP member), not a filtered set. Every member is exported (`exported=true`, empty `missing_reason`). `evidence_class` separates original input evidence, actual build output evidence, and post-hoc audit reports.
3. `02-pins-source-and-output/target-mapping.csv` maps all **107** targets from npm original -> assembly -> archive member -> declared pruning status. `02-pins-source-and-output/` holds the 107 `original/`, 107 `assembled/`, 100 `archive/members/`, 6 `archive/support/` and 5 `assembly-support/` files. The seven *not* in the archive are `04-build-and-transform/expected-pruned-proof.json` / `.csv`. Their seven assembly/type/prune rows are complete; the retained JS raw bytes exist for six of seven, while P041's historical retained JS path is missing from the original ZIP and is marked UNAVAILABLE.
4. `03-npm-integrity/` holds the 88 original `.tgz` bytes, `package-integrity.csv` / `.json` with SHA-512 versus lock integrity, and the verified original `dsh-fs-local` JS hash.
5. `04-build-and-transform/` holds the 159 patches, 220-row conversion record, generated 555-hunk index, 31,344,128-byte GNU tar header stream, full 58,794-path index, original logs, warnings and `verify-raw.py`. The source ZIP's original README is here as `README.md`.
6. `05-verification/` gives the reproducible report, machine results, commands and unavailable-evidence list. `file-manifest.csv` lists the size and SHA-256 of every delivered file; root `SHA256SUMS.txt` is the independent manifest.

## UTF-8 and splitting

**527** source members decode as UTF-8 text and **89** are binary (`88` `.tgz` and the GNU tar header stream; see `binary-files.csv`). Binary files are exported as original bytes; they are not claimed to be human-readable text. Every UTF-8 member larger than **1,000,000 bytes** is split deterministically into **5** sets with **25** parts total: each part is a valid UTF-8 byte interval no longer than the limit, listed with seq, `byte_start`, exclusive `byte_end`, byte count and SHA-256 in `split-index.json` / `.csv`. The full original export is also present. Reassemble parts in ascending seq order and compare byte count and the original `original_sha256`; `reassemble-parts.py` performs that read-only check. Do not treat a single part as the whole file.

## Important boundaries

`evidence_class=post_hoc_audit_report` contains prior hash tables, scans and annotations; it is not a new test or build output. The original strict pins checker exited 1 (`NOT_SATISFIED`); the 107/100/7 reconciliation is layered evidence, not a signed acceptance. Historical 23 ELF warnings, two D1 HMR warnings, and existing Android/chroot limitations are preserved in `records/` and must not be invented away. Python `x86_64` two-sided baseline testing was not run in this task. See `05-verification/verification-report.md` and `unavail-evidence.csv` for scope and unavailable items.
