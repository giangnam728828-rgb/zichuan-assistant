# Evidence read-through verification report

**Task:** `ZA-P0-PR4B-T2-PINS-READABLE-EVIDENCE-001`  
**Role:** coding AI evidence readabilisation; ChatGPT supervisor independent audit  
**Delivery status:** evidence readabilisation report only — **not T2 Pins PASS, not T2 baseline PASS, not PR-4B acceptance**.  
**Reported at:** 2026-12-29T21:15:06+08:00

## 1. Original archive identity

The source is the original evidence ZIP read from GitHub branch `evidence/za-p0-pr4b-postfix-recovery-001-t2-pins-raw`, commit `431f86b811e060bfb91e8fc8b103a0e5d53af64d`, path `evidence/ZA-P0-PR4B-POSTFIX-RECOVERY-001-T2-PINS-RAW-EVIDENCE-SUPPLEMENT-001/ZA-P0-PR4B-POSTFIX-RECOVERY-001-T2-PINS-RAW-EVIDENCE-SUPPLEMENT-001.zip`.

| Check | Observed |
|---|---|
| Git blob SHA-1 | `59a06e1d3978cec2ffebdbb11ce2f027bc0b11dc` |
| Declared bytes / actual bytes | 16,254,941 / 16254941 |
| Declared SHA-256 | `68550207434a9fdc5ea7786d62e2b107531c52dfee21c1b43dd558a6d2754d53` |
| Recomputed SHA-256 | `68550207434a9fdc5ea7786d62e2b107531c52dfee21c1b43dd558a6d2754d53` |
| External SHA-256 match | PASS |
| ZIP CRC32 (all members) | PASS — zipfile.ZipFile.testzip() returned None, 616/616 |
| Internal `SHA256SUMS.txt` | PASS — 615/615 entries, manifest SHA-256 `b15033d97a6fd4fec9dc3d77feeaaae4621bf0700156356c7dfb9c5317e08394` |
| Extraction | PASS — 616 files, 79,921,264 bytes, exit 0, no error; all exported bytes equal ZIP bytes |

The external SHA-256, ZIP CRC32, and internal 615-entry manifest are three separate results and are recorded separately in `00-original-archive/archive-identity.json`, `archive-members.csv` and this report.

## 2. Environment and tool record

- OS release: `{'NAME': 'Ubuntu', 'ID': 'ubuntu', 'PRETTY_NAME': 'Ubuntu 24.04.5 LTS', 'VERSION_ID': '24.04', 'VERSION': '24.04.5 LTS (Noble Numbat)', 'VERSION_CODENAME': 'noble', 'ID_LIKE': 'debian', 'HOME_URL': 'https://www.ubuntu.com/', 'SUPPORT_URL': 'https://help.ubuntu.com/', 'BUG_REPORT_URL': 'https://bugs.launchpad.net/ubuntu/', 'PRIVACY_POLICY_URL': 'https://www.ubuntu.com/legal/terms-and-policies/privacy-policy', 'UBUNTU_CODENAME': 'noble', 'LOGO': 'ubuntu-logo'}`
- Architecture / OS: `aarch64` / `Linux`
- UID/EUID: `0` / `0` — root on Android-hosted PRoot; **not non-root, not native x86_64**
- Python: `Python 3.12.15`; Node: `v24.22.1`
- ZIP tool: DSH `zipfile.ZipFile`; ZIP64_VERSION=45, MAX_EXTRACT_VERSION=63, LZMA_VERSION=63, file `/opt/python/lib/python3.12/zipfile/__init__.py`
- Working directory: `/root/workspace/za-pins-readable-VcxFF7uy`
- Download: anonymous HTTPS GET via DSH `urllib.request`; HTTP 200; recorded in `00-original-archive/archive-identity.json` → `download`
- Complete extraction: true (616/616; errors empty)
- Exact command/exit list: `05-verification/verification-commands.txt`; structured results: `verification-results.json`.

## 3. All-member coverage and readability

- Source members in ZIP: **616**; delivered `evidence-index.csv` and `.json` rows: **616**; all `exported=true`; `missing_reason` empty for every member; no source member omitted.
- UTF-8 text members: **527**; binary members: **89** (88 `.tgz` npm tarballs and one 31,344,128-byte GNU tar header stream). Binary originals are delivered byte-for-byte; no claim they were parsed as text.
- Text over **1000000** bytes: **5** members split into **25** deterministic UTF-8-safe parts. Full original export is also retained. Each part has seq, byte_start, exclusive byte_end, length, SHA-256 in `01-index/split-index.json` / `.csv`; concatening in seq gives the recorded original SHA-256. `reassemble-parts.py` passed for all sets.
- `00-original-archive/archive-members.csv` has every ZIP member's original path, file type, CRC32 (the ZIP central-directory value), byte count, original SHA-256, export flag, export path and missing reason.
- Evidence classes are recorded per row: `original_input_evidence`, `actual_build_output_evidence`, `post_hoc_audit_report` (see `04-build-and-transform/EVIDENCE-LAYERS.md` and the index).

## 4. Pins source / assembly / final result traceability

The original archive's own arrays were corroborated by actual hashes on delivered bytes; they were not taken as proof by themselves.

- **107** target records in `02-pins-source-and-output/target-mapping.csv` / `.json` (`P001`..`P107`) map each original npm member → assembly file → archive member or absent status.
- **107** `original/` files (SHA-256 match each target npm original) and **107** `assembled/` files (SHA-256 match each target assembly) are delivered. **100** retained target files in `02-pins-source-and-output/archive/members/` match both their assembly末态 and archive hash; **0** inconsistent files; **7** absent from the full 58,794-path index.
- The seven absent targets are P037, P039, P041, P043, P044, P094, P095. Each row points to its actual assembly file, declaration proof, `drop_reason=dev-metadata`, derived effective value 1, original build environment key absent, and retention/JS status. See `04-build-and-transform/expected-pruned-proof.csv` / `.json`. The old strict `exit 1` / `NOT_SATISFIED` is retained; this is not a new strict-pin pass claim.
- **Explicit missing evidence:** P041's historical `retained_entry_path` `opt/dsh/node_modules/@deepseek-ai/dsh-llm/lib/types/types.js` is not a member of the original ZIP. No replacement bytes were reconstructed. Its old hash is retained but the raw bytes are **UNAVAILABLE** (see `unavail-evidence.csv` U09). Six of seven retained JS raw files were present and hash-matched. This is an explicit missing record, not a hidden failure.

## 5. npm original dependencies

- **88/88** original tarballs exported verbatim as `03-npm-integrity/npm/N001.tgz` … `N088.tgz`; **0 BLOCKED**.
- `package-integrity.csv` / `.json` give package, version, original path, export path, bytes, SHA-256, lock `integrity`, actual SHA-512 hex and comparison result (88/88 match), lock version match (88/88) and tarball package.json match (88/88). The full lock is at `04-build-and-transform/runtime/locks/dsh-0.2.2-rc.1/package-lock.json`.
- `03-npm-integrity/source-js-check.json` verifies the original `@deepseek-ai/dsh-fs-local` JS at SHA-256 `d6d3115d4584a236746929d654ede98a0bc365fa4247567ba110971657fd7f90`; direct copy in `03-npm-integrity/source-js/` and its tarball member both match.

## 6. Build and transformation evidence

- **159** Android patches are present under `04-build-and-transform/runtime/patches/` with original `pins.json`, `series`, target report and dsh-patches list; `patches-159.csv` lists each patch SHA-256 and counts. **220** transformation rows are in `04-build-and-transform/index/transitions-220.csv`; **555** hunk rows (each with target/patch mapping, byte offsets not supplied because unavailable, old/new byte hashes and original diff header line) are in `hunks-555.csv` and `.json`. These are derived audit indexes, not rerun build outputs.
- **GNU tar header stream** `04-build-and-transform/archive/headers.gnu.bin` (31,344,128 bytes) and **full 58,794-row path index** `paths.jsonl` are exported byte-for-byte; both belong to the post-hoc archive scan (build-output-derived evidence class).
- **Runtime JS hash record:** `runtime-js-hashes.csv` / `.json` cover all 100 present targets with original/assembly/archive SHA-256 and match. Original build logs and exit data are preserved under `04-build-and-transform/records/05-build-1/` (stdout/stderr/source files); no new build was run.
- **Preserved warnings:** 23 ELF LOAD 16 KiB warnings and two D1 HMR logger.warn lines (events 15 and 16) are retained from original records; no waiver. Historical chroot smoke is not Android device acceptance. Historical HMR/T5/T6/repeat records were read, not rerun.
- `verify-raw.py` is copied unmodified; dependency note is `04-build-and-transform/verify-raw-dependencies.md`. It requires DSH environment modules (not zero-dependency). In this environment it was executed with the external original XZ and returned exit 0 (six summary lines in `05-verification/verify-raw.stdout.txt`).

## 7. Verification executed now

The final read-only verifier `verify-readable.py` exited **0**. 11 checks, **0 failures**. It verified: original ZIP SHA-256/size; ZIP CRC; internal 615-entry SHA-256; all 616 source export bytes; UTF-8 split reassembly; 107 target mapping and 100 archive hits / 7 proof; 88 npm SHA-512/lock/integrity comparisons; original JS hash; 159/220/555 transformation index counts; 23 ELF + 2 D1 warnings and old strict record; no symlinks. Detailed checks and method are in `verif-results.json` and `verify-readable.stdout.json`.

**Debug/fix note:** local generator attempts failed transiently on Python string join, archive path field, target field and absent P041 retained JS handling before the final successful build. They are recorded in `verification-results.json` → `local_development_failures` and `verification-commands.txt`; no failed-attempt delivery file was kept. No product build, install, test or PR was executed.

## 8. What is historical / not independently verified

- Historical claims not rerun: original ARM64 build exit 0; HMR 58/58; regression T5 24/24, T6 617/617, repeat 118/118; historical chroot smoke; original strict pin verdict. Their original records are supplied; this task did not re execute them.
- `UNAVAILABLE` in the original ZIP (see `unavail-evidence.csv`): explicit `PRUNE_DEV_METADATA` env entry, per-file prune log, full `rootfs-arm64-v8a.tar.xz` payload (external XZ required for full digest), unredacted D1 capture, unreviewed ABI manifest, full non-target source tree, P041 retained JS, and no native-x86_64/Android-device test results. The file `unavailable-evidence.csv` is an identical alias for the requested name.
- Python two-sided baseline remains NOT_RUN; no failure signatures are inferred. This task does not claim T2 Pins PASS or T2 / PR-4B acceptance.

## 9. Publication of this package

This directory is delivered as individual files on branch `evidence/za-p0-pr4b-t2-pins-readable-evidence-001`, path `evidence/ZA-P0-PR4B-T2-PINS-READABLE-EVIDENCE-001/`; no package ZIP is needed for reading. Each source member is a separate Git blob, and `SHA256SUMS.txt` (680 entries) is at the package root so every file can be checked individually. The commit message records the parent raw-ZIP commit `431f86b811e060bfb91e8fc8b103a0e5d53af64d` and the related ZIP SHA-256.
