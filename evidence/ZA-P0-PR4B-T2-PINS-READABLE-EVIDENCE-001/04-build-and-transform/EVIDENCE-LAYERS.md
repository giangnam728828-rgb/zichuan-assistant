# Evidence layers

- `original_input_evidence`: npm tarballs, extracted npm members, locked source inputs, runtime patches/scripts/locks and fixed-start records. No product byte was recreated.
- `actual_build_output_evidence`: `assembled/`, `archive/members/`, `archive/support/`, `archive/headers.gnu.bin`, direct build logs, `build-report.json`, build exit/status records and runtime metadata.
- `post_hoc_audit_report`: generated hash tables, paths index, scan reports, previous audit reports and READMEs. These are marked in `01-index/evidence-index.csv` by `evidence_class` and are not new product tests.

`hunks-555.csv` is a derived index built from the 159 source diffs and the 220-row conversion record; it is not a new build. `expected-pruned-proof.csv` lists the seven specific `.d.ts` items with assembly hash, zero occurrence in the full 58,794-path index, drop reason and retained JS identity. Retained runtime JS raw bytes are present for six of the seven; P041's historical retained JS path is absent from the original ZIP and explicitly marked UNAVAILABLE. `runtime-js-hashes.csv` lists all 100 present targets with their three source/assembly/archive hashes.
