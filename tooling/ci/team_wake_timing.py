"""One-shot diagnostics in a disposable checkout of a pinned historical SHA.

Only the CI checkout is instrumented. The original test (including its 120ms
assertion) runs once untouched, then 20 times with in-memory tracing. Controls
inject latency before the first user rename, never a synthetic timer or send.
"""
import difflib
import json
from pathlib import Path
import subprocess
import sys

TEST = Path('test/team/team_orchestrator_test.dart')
ORCH = Path('lib/team/team_orchestrator.dart')
STORE = Path('lib/team/team_store.dart')
NAME = '唤醒配置落盘，重开编排器后接着催'


def patch(original, mode):
    files = original.copy()

    def replace(path, before, after):
        if files[path].count(before) != 1:
            raise ValueError((path, before))
        files[path] = files[path].replace(before, after)

    def mark(path, anchor, event):
        replace(path, anchor, f"wakeTrace('{event}');\n    " + anchor)

    # A single monotonic clock shared by both orchestrators and their store.
    replace(STORE, 'class TeamStore {', '''final _elapsed = Stopwatch()..start();
final wakeLog = <String>[];
void wakeTrace(String event) => wakeLog.add('${_elapsed.elapsedMicroseconds}:$event');
class TeamStore {''')
    mark(STORE, 'await tmp.writeAsString', 'write:${state.rev}')
    replace(STORE, 'await tmp.rename(_file(state.id).path);', '''wakeTrace('flushed:${state.rev}');
      if (state.rev == 3 && const bool.fromEnvironment('WAKE_SLOW')) {
        wakeTrace('stall');
        await Future<void>.delayed(const Duration(milliseconds: 180));
      }
      wakeTrace('rename:${state.rev}');
      await tmp.rename(_file(state.id).path);
      wakeTrace('renamed:${state.rev}');''')
    mark(ORCH, 'final startedAt = _clock();\n    return _serial', 'send:busy=${_locks.containsKey(teamId)}')
    mark(ORCH, 'return _serial(teamId, () async {\n      if (_gone(teamId))', 'enqueue')
    mark(ORCH, 'if (_abortedAt[teamId] case', 'serial')
    mark(ORCH, 'final after = await _update(teamId, (current) {\n        final parsed', 'submitUser')
    mark(ORCH, 'final parsed = parseMentions(current.teammates, body);', 'mutateUser')
    mark(ORCH, 'if (targets.isEmpty) return after;', 'visible:${after.rev}')
    mark(ORCH, 'final loaded = _latest[teamId] ?? await _store.load(teamId);', 'load:cached=${_latest.containsKey(teamId)}')
    mark(ORCH, '_disposed = true;', 'dispose:${identityHashCode(this)}')
    mark(ORCH, 'timer.cancel();', 'cancel')
    mark(ORCH, 'if (_disposed || _gone(teamId)) return;', 'wake:disposed=$_disposed:gone=${_gone(teamId)}')
    mark(ORCH, 'if (state == null || state.wakeMinutes == null) return;',
         'guard:mins=${state?.wakeMinutes}:active=${_active.contains(teamId)}:aborted=${_aborted.contains(teamId)}:run=${_runActive.contains(teamId)}')
    replace(ORCH, '(_) => _wake(state.id)', '''(t) {
      wakeTrace('timer:${identityHashCode(this)}:${t.tick}');
      _wake(state.id);
    }''')
    mark(ORCH, '_wakeTimers[state.id] = Timer.periodic', 'register:${identityHashCode(this)}')
    replace(ORCH, 'await send(teamId, state.wakePrompt);\n    } catch (_) {', '''await send(teamId, state.wakePrompt);
    } catch (e) {
      wakeTrace('error:$e');''')
    mark(ORCH, 'await _store.save(next.copyWith(running: const []));', 'saving:${next.rev}:disposed=$_disposed')
    mark(ORCH, '_latest[teamId] = next;\n      _emit(next);', 'publish:${next.rev}:disposed=$_disposed')
    replace(TEST, 'await orch.dispose();\n    if (dir.existsSync())', '''await orch.dispose();
    wakeTrace('teardown');
    print('WAKE|' + wakeLog.join('|'));
    if (dir.existsSync())''')
    anchor = "expect(restored.wakePrompt, '进度如何');"
    replace(TEST, anchor, anchor + "\n      wakeTrace('restored');")
    start = files[TEST].index(anchor)
    at = files[TEST].index('      expect(after.messages', start)
    files[TEST] = files[TEST][:at] + "      wakeTrace('sample:${after.messages.where((m) => m.role == TeamMsgRole.user).length}');\n" + files[TEST][at:]
    if mode == 'control':
        # Take the same sample and preserve the original expectation. Observe
        # subsequent writes independently even if that expectation fails.
        a = files[TEST].index('      expect(after.messages', start)
        b = files[TEST].index('\n', a)
        files[TEST] = files[TEST][:a] + '''      try {
  ''' + files[TEST][a:b] + '''
      } finally {
        if (const bool.fromEnvironment('WAKE_DISPOSE')) {
          await orch.dispose();
          wakeTrace('disposed');
        } else {
          await orch.setWake(team.id, null);
          wakeTrace('disabled');
        }
        await Future<void>.delayed(const Duration(milliseconds: 650));
        final disk = (await store.load(team.id))!;
        wakeTrace('disk:${disk.messages.where((m) => m.role == TeamMsgRole.user && m.text == '进度如何').length}');
      }''' + files[TEST][b:]
    return files


def main(out):
    original = {p: p.read_text() for p in (TEST, ORCH, STORE)}
    rows = []

    def run(label, *flags):
        dest = out / label
        dest.mkdir()
        report = dest / 'result.jsonl'
        cmd = ['flutter', 'test', '--no-pub', '--reporter', 'expanded', '--file-reporter',
               f'json:{report}', '--plain-name', NAME, *flags, str(TEST)]
        with (dest / 'console.log').open('wb') as log:
            rc = subprocess.run(cmd, stdout=log, stderr=subprocess.STDOUT).returncode
        data = [json.loads(x) for x in report.read_text().splitlines()] if report.exists() else []
        ids = [v['test']['id'] for v in data if v['type'] == 'testStart' and v['test']['name'].endswith(NAME)]
        done = [v['result'] for v in data if v['type'] == 'testDone' and v['testID'] in ids and not v['skipped']]
        trace = [v['message'] for v in data if v['type'] == 'print' and v['message'].startswith('WAKE|')]
        row = dict(label=label, command=cmd, exit=rc, ids=ids, done=done, trace=trace)
        with (out / 'runs.jsonl').open('a') as f:
            print(json.dumps(row, ensure_ascii=False), file=f)
        print(label, rc, done, len(trace), flush=True)
        rows.append(row)

    run('untouched')
    for mode in ('trace', 'control'):
        candidate = patch(original, mode)
        with (out / f'{mode}.diff').open('w') as diff:
            for p, text in candidate.items():
                diff.writelines(difflib.unified_diff(original[p].splitlines(True), text.splitlines(True), str(p), str(p)))
                p.write_text(text)
        if mode == 'trace':
            for i in range(20):
                run(f'trace-{i+1:02d}')
        else:
            run('slow-close', '--dart-define=WAKE_SLOW=true')
            run('slow-dispose', '--dart-define=WAKE_SLOW=true', '--dart-define=WAKE_DISPOSE=true')
    # Preserve *all* primary and adverse results. A failing historical
    # assertion remains red, even for the deliberately delayed controls.
    if any(r['exit'] or r['done'] != ['success'] or
           (r['label'] != 'untouched' and len(r['trace']) != 1) for r in rows):
        raise SystemExit(1)


if __name__ == '__main__':
    main(Path(sys.argv[1]).resolve())
