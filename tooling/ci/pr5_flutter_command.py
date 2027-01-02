"""Capture a terminal receipt even when the test process did not terminate normally."""
import json
import os
import signal
import subprocess
from contextlib import ExitStack
from datetime import datetime, timezone
from time import monotonic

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


def _snapshot(pgid, files):
    """Best effort only: sampled states don't prove group teardown or reporter health."""
    sample = dict(at=now(), members=None, scan='unavailable')
    for key, path in files.items():
        try:
            sample[key + '_bytes'] = path.stat().st_size
        except OSError:
            sample[key + '_bytes'] = None
    members = []
    deadline = monotonic() + 0.1
    scan = 'sampled'
    try:
        with os.scandir('/proc') as entries:
            for entry in entries:
                if monotonic() >= deadline or len(members) >= 64:
                    scan = 'partial'
                    break
                if not entry.name.isdecimal():
                    continue
                pid = int(entry.name)
                try:
                    if os.getpgid(pid) != pgid:
                        continue
                    # No command lines or environment. Recheck the group and
                    # session from the same read as the process state.
                    with open(entry.path + '/stat', encoding='utf-8', errors='replace') as stat:
                        head, tail = stat.read(2048).rsplit(')', 1)
                    state, ppid, group, session = tail.split()[:4]
                    if int(group) == pgid and int(session) == pgid:
                        members.append(dict(pid=pid, ppid=int(ppid), state=state, comm=head.partition('(')[2]))
                except (OSError, ValueError, OverflowError):
                    scan = 'partial'
        sample.update(members=members, scan=scan)
    except (OSError, AttributeError):
        pass
    return sample


def _terminate(proc, rec, files):
    info = rec['termination'] = dict(signal='SIGKILL', sent=False, reaped=False,
                                     before=_snapshot(proc.pid, files))
    try:
        try:
            os.killpg(proc.pid, signal.SIGKILL)
            info['sent'] = True
        except ProcessLookupError:
            info['signal_error'] = 'ProcessLookupError'
        finally:
            # Only the direct child can be reaped here. Never use this as the test exit.
            rec['termination_returncode'] = proc.wait(timeout=10)
            info['reaped'] = True
    finally:
        info['after'] = _snapshot(proc.pid, files)


def run(raw, cwd, name, args, split=False, timeout=600, report=None):
    """Use files, not PIPE: preserve even partial planner output. Never synthesize exit 0.

    report=(targets, plan) requests Flutter event accounting. The caller also gets the
    parsed data so that the (potentially large) stream need not be read into memory twice.
    """
    raw.mkdir(parents=True, exist_ok=True)
    log, out, events = (raw / (name + suffix) for suffix in ('.log', '.txt', '.jsonl'))
    rec = dict(argv=args, started_at=now(), timeout=timeout, timed_out=False, exit=None,
               status='ERROR', jsonl_complete=None if report is None else False, incomplete_tests=[])
    if report is not None:
        rec['diagnostic_status'] = 'INCOMPLETE'
    rows, health = [], None
    try:
        try:
            with ExitStack() as stack:
                stream = stack.enter_context(log.open('wb'))
                stdout = stack.enter_context(out.open('wb')) if split else stream
                proc = subprocess.Popen(args, cwd=cwd, stdout=stdout, stderr=stream, start_new_session=True)
                rec.update(pid=proc.pid, pgid=proc.pid, sid=proc.pid)
                try:
                    rec['exit'] = proc.wait(timeout=timeout)
                    rec['status'] = 'SUCCESS' if proc.returncode == 0 else 'FAILED'
                except subprocess.TimeoutExpired:
                    rec.update(timed_out=True, status='TIMEOUT')
                    files = {'log': log}
                    if split:
                        files['stdout'] = out
                    if report is not None:
                        files['jsonl'] = events
                    _terminate(proc, rec, files)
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
                if rec['jsonl_complete'] and health['evidence_complete'] and 'error' not in rec:
                    rec['diagnostic_status'] = 'COMPLETE'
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
    if 'diagnostic_status' in cmd:
        check(cmd['diagnostic_status'] == 'INCOMPLETE' or
              (cmd['diagnostic_status'] == 'COMPLETE' and cmd['timed_out'] is False
               and cmd['exit'] in (0, 1) and cmd['jsonl_complete'] is True),
              'contradictory diagnostic status')
    if 'termination' in cmd:
        info = cmd['termination']
        check(cmd['timed_out'] is True and isinstance(info, dict) and info['signal'] == 'SIGKILL'
              and type(info['sent']) is bool and info['reaped'] is True
              and type(cmd.get('termination_returncode')) is int, 'contradictory termination info')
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
