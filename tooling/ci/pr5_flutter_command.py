"""Capture a terminal receipt even when the test process did not terminate normally."""
import json
import os
import signal
import subprocess
from contextlib import ExitStack
from datetime import datetime, timezone

from pr5_flutter_events import check, digest, parse


def save(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + '.tmp')
    tmp.write_text(json.dumps(data, sort_keys=True, ensure_ascii=False, indent=2) + '\n')
    tmp.replace(path)


def now():
    return datetime.now(timezone.utc).isoformat()


def describe(path, prefix):
    return {prefix + '_bytes': path.stat().st_size, prefix + '_sha256': digest(path)}


def run(raw, cwd, name, args, split=False, timeout=600, report=None):
    """Use files, not PIPE: preserve even partial planner output. Never synthesize exit 0.

    report=(targets, plan) requests Flutter event accounting. The caller also gets the
    parsed data so that the (potentially large) stream need not be read into memory twice.
    """
    raw.mkdir(parents=True, exist_ok=True)
    log, out, events = (raw / (name + suffix) for suffix in ('.log', '.txt', '.jsonl'))
    rec = dict(argv=args, started_at=now(), timeout=timeout, timed_out=False, exit=None,
               status='ERROR', jsonl_complete=None if report is None else False, incomplete_tests=[])
    rows, health = [], None
    try:
        try:
            with ExitStack() as stack:
                stream = stack.enter_context(log.open('wb'))
                stdout = stack.enter_context(out.open('wb')) if split else stream
                proc = subprocess.Popen(args, cwd=cwd, stdout=stdout, stderr=stream, start_new_session=True)
                try:
                    rec['exit'] = proc.wait(timeout=timeout)
                    rec['status'] = 'SUCCESS' if proc.returncode == 0 else 'FAILED'
                except subprocess.TimeoutExpired:
                    rec.update(timed_out=True, status='TIMEOUT')
                    # flutter spawns dart and flutter_tester. Stop writers before hashing files
                    # or starting a repeat. SIGKILL's returncode is not the test exit code.
                    try:
                        os.killpg(proc.pid, signal.SIGKILL)
                    except ProcessLookupError:
                        pass
                    rec['termination_returncode'] = proc.wait(timeout=10)
        except (OSError, ValueError, subprocess.SubprocessError) as exc:
            rec['error'] = f'{type(exc).__name__}: {exc}'
        finally:
            rec['ended_at'] = now()
        if log.is_file():
            rec.update(describe(log, 'log'))
        if split and out.is_file():
            rec.update(describe(out, 'stdout'))
        if report is not None:
            if events.is_file():
                rec.update(describe(events, 'jsonl'))
            try:
                rows, health = parse(events, *report, rec['exit'])
                rec.update(jsonl_complete=health['stream_complete'] and not rec['timed_out'],
                           incomplete_tests=health['incomplete_tests'])
            except (OSError, ValueError, KeyError, TypeError, IndexError) as exc:
                rec['report_error'] = f'{type(exc).__name__}: {exc}'
    finally:
        save(raw / (name + '-command.json'), rec)
    if report is None:
        return rec['exit']
    return rec, rows, health


def verify_record(raw, name, cmd, args, timeout, split=False):
    check(cmd['argv'] == args and cmd['timeout'] == timeout, 'wrong command or timeout')
    start, end = [datetime.fromisoformat(cmd[k]) for k in ('started_at', 'ended_at')]
    check(start.tzinfo and end.tzinfo and end >= start, 'bad command timestamps')
    files = [('.log', 'log')]
    if split:
        files.append(('.txt', 'stdout'))
    if ('--file-reporter' in args or cmd.get('jsonl_complete') is not None
            or 'jsonl_sha256' in cmd or (raw / (name + '.jsonl')).is_file()):
        files.append(('.jsonl', 'jsonl'))
    for ext, prefix in files:
        path = raw / (name + ext)
        check(path.is_file(), f'missing {path.name}')
        check(type(cmd[prefix + '_bytes']) is int and
              all(cmd[k] == v for k, v in describe(path, prefix).items()), f'damaged {prefix}')
    check('error' not in cmd and 'report_error' not in cmd, 'command or reporter error')
    if cmd['timed_out'] is True:
        # A verified timeout is replayable, not a completed test process. Even a
        # zero returncode from reaping the process cannot supply the missing exit.
        check(cmd['status'] == 'TIMEOUT' and cmd['exit'] is None and
              ('termination_returncode' not in cmd or type(cmd['termination_returncode']) is int),
              'contradictory TIMEOUT receipt')
        return
    check(cmd['timed_out'] is False and type(cmd['exit']) is int and 'termination_returncode' not in cmd
          and cmd['status'] == ('SUCCESS' if cmd['exit'] == 0 else 'FAILED'),
          f'incomplete command: {cmd.get("status")}')
