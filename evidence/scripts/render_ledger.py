"""Render the 133-row closure CSV to a human-readable audit table."""
import csv, sys
from pathlib import Path

source = Path(sys.argv[1]).resolve()
target = Path(sys.argv[2]).resolve()
with source.open(encoding='utf-8-sig') as f:
    rows = list(csv.DictReader(f))
counts = {}
for row in rows:
    counts[row['VERDICT']] = counts.get(row['VERDICT'], 0) + 1
with target.open('w') as out:
    print('# PR-5 Stage 2 common-env closure｜133 组语义复核', file=out)
    print('', file=out)
    print('**范围：** 原始 `declared-133-REGISTRATION-ONLY.csv` 的 133 个 distinct labels；额外 20 个 helper 消费者单列在 `STAGE2_EXTRA_PREFIX_READERS`，不混入本表。`env injection != consumption`：120 组由 common 注入目标环境，另 13 组是 argv 路径组；仅记录注入不算 KEEP。', file=out)
    print('', file=out)
    print('**方法：** 从固定候选 `tooling/ohos/run-gates.py` 重新采集注册、按实际合并后的 env 值区分目标前缀（`<OUT>/targets/ohos-prefix`）与 `OHOS_TEST_BASE_PREFIX=<IN>/android_pristine`；对每组入口 test/script、静态 import 以及可达字符串引用脚本做闭包，扫描有效目标 env key 和 literal `targets/ohos-prefix`。每行证据文件 `evidence/stage2/witnesses/` 含完整闭包、命中行与 SHA-256。', file=out)
    print('', file=out)
    print('| Verdict | Count |', file=out)
    print('|---|---:|', file=out)
    for key in ('KEEP','REMOVE','UNRESOLVED'):
        print(f'| {key} | {counts.get(key, 0)} |', file=out)
    print('', file=out)
    print('## KEEP｜有实际目标前缀消费证据', file=out)
    print('', file=out)
    print('| label | mode | plan / registration | 消费点（path:line:symbol） | 证据文件 | SHA-256 |', file=out)
    print('|---|---|---|---|---|---|', file=out)
    for row in rows:
        if row['VERDICT'] != 'KEEP':
            continue
        points = row['consumptionPoints'].replace('|', '\\|')
        print('| {label} | {mode} | {registration} | {points} | {evidenceFile} | {evidenceSha256} |'.format(
            label=row['label'], mode=row['mode'], registration=row['registration'], points=points,
            evidenceFile=row['evidenceFile'], evidenceSha256=row['evidenceSha256']), file=out)
    print('', file=out)
    print('## REMOVE｜只有注入、闭包内无目标读取', file=out)
    print('', file=out)
    print('| label | mode | registration | closure files | 证据文件 | SHA-256 | 判定依据 |', file=out)
    print('|---|---|---|---:|---|---|---|', file=out)
    for row in rows:
        if row['VERDICT'] != 'REMOVE':
            continue
        print('| {label} | {mode} | {registration} | {closure} | {evidenceFile} | {evidenceSha256} | {reason} |'.format(
            label=row['label'], mode=row['mode'], registration=row['registration'],
            closure=row['transitiveClosureFiles'], evidenceFile=row['evidenceFile'],
            evidenceSha256=row['evidenceSha256'], reason=row['semantReason'].replace('|', '\\|')), file=out)
    print('', file=out)
    print('**边界：** 本表是静态源码语义复核及其证据，不是 133 组实测通过证明；Runtime/Route Guard/Flutter/外部输入按 B 其他分项记录。', file=out)
print('rendered', target)
