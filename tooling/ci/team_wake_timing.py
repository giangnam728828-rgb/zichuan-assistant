"""Run unmodified Flutter tests in fresh processes and retain every outcome."""
import json
from pathlib import Path
import subprocess
import sys

GROUP = '定时唤醒'
RESTART = '唤醒配置落盘，重开编排器后接着催'


def run(out, label, *args):
    report = out / f'{label}.jsonl'
    cmd = ['flutter', 'test', '--no-pub', '--reporter', 'expanded',
           '--file-reporter', f'json:{report}', *args]
    with (out / f'{label}.log').open('wb') as log:
        rc = subprocess.run(cmd, stdout=log, stderr=subprocess.STDOUT).returncode
    events = [json.loads(s) for s in report.read_text().splitlines()] if report.exists() else []
    wake = {e['test']['id']: e['test']['name'] for e in events
            if e['type'] == 'testStart' and e['test']['name'].startswith(GROUP + ' ')}
    passed = [wake[e['testID']] for e in events if e['type'] == 'testDone'
              and e['testID'] in wake and e['result'] == 'success' and not e['skipped']]
    complete = [e['success'] for e in events if e['type'] == 'done'] == [True]
    ok = (rc == 0 and complete and len(set(passed)) == len(wake) >= 13
          and passed.count(f'{GROUP} {RESTART}') == 1)
    row = dict(label=label, command=cmd, exit=rc, complete=complete, wakePassed=passed, ok=ok)
    with (out / 'results.jsonl').open('a') as summary:
        print(json.dumps(row, ensure_ascii=False), file=summary)
    print(label, 'exit', rc, 'wake', len(passed), '/', len(wake), 'ok', ok, flush=True)
    return ok


if __name__ == '__main__':
    output = Path(sys.argv[1]).resolve()
    results = [run(output, f'wake-{i:02d}', '--plain-name', GROUP,
                   'test/team/team_orchestrator_test.dart') for i in range(1, 21)]
    results.append(run(output, 'team', 'test/team'))
    if not all(results):
        raise SystemExit(1)
