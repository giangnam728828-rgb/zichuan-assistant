"""Host/source attestations and common member placement for PR5 diagnostics."""
import hashlib
import importlib.util
import json
import os
import platform
import re
import subprocess
from collections import Counter, defaultdict
from pathlib import Path

from pr5_flutter_events import check, digest

UNAVAILABLE = 'unavailable'
PACKAGES = ('fonts-noto-cjk', 'fonts-noto-cjk-extra', 'python3-pil', 'libc6', 'libfontconfig1',
            'libfreetype6', 'libharfbuzz0b', 'libstdc++6')
FLUTTER = ('frameworkVersion', 'frameworkRevision', 'engineRevision', 'dartSdkVersion', 'channel')
HOST = ('os', 'arch', 'image', 'image_version', 'kernel', 'locale', 'locale_dump', 'timezone',
        'fonts', 'matched', 'flutter', 'dart', 'java', 'python', 'packages')


def fingerprint(fields):
    return hashlib.sha256(json.dumps(fields, sort_keys=True, separators=(',', ':')).encode()).hexdigest()


def probe(fn, *args):
    try:
        return fn(*args) or UNAVAILABLE
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError):
        return UNAVAILABLE


def host_environment():
    def read(*args):
        return subprocess.check_output(args, text=True, stderr=subprocess.STDOUT, timeout=60).strip()

    def cpu_model():
        for line in Path('/proc/cpuinfo').read_text().splitlines():
            if line.startswith('model name'):
                return line.partition(':')[2].strip()

    info = probe(platform.freedesktop_os_release)
    os_id = [probe(lambda: info[k]) for k in ('ID', 'VERSION_ID')]
    font = probe(read, 'fc-match', '-f', '%{file}', 'Noto Sans CJK SC')
    fonts = probe(lambda: {str(p): probe(digest, p) for p in sorted(Path(font).parent.glob('*CJK*'))
                           if p.is_file()}) if font != UNAVAILABLE else UNAVAILABLE
    # Warm up first so first-use banners cannot contaminate the machine output.
    version = probe(read, 'flutter', '--version')
    machine = probe(lambda: json.loads(read('flutter', '--version', '--machine')))
    fields = dict(os=os_id, arch=probe(platform.machine), cpu_model=probe(cpu_model),
                  image=probe(os.getenv, 'ImageOS'), image_version=probe(os.getenv, 'ImageVersion'),
                  kernel=probe(read, 'uname', '-sr'), locale=[probe(os.getenv, k) for k in ('LANG', 'LC_ALL')],
                  timezone=probe(os.getenv, 'TZ'), locale_dump=probe(read, 'locale'), fonts=fonts, matched=font,
                  flutter={k: probe(lambda: machine[k]) for k in FLUTTER}, dart=probe(read, 'dart', '--version'),
                  java=probe(read, 'java', '-version'), python=probe(read, 'python3', '--version'),
                  packages={k: probe(read, 'dpkg-query', '-W', '-f=${Version}', k) for k in PACKAGES})
    return fields, version


def host_issues(fp):
    def valid(value):
        return isinstance(value, str) and value.strip() and value != UNAVAILABLE

    errors = []
    for key in HOST:
        value = fp.get(key)
        if key in ('os', 'locale'):
            if not isinstance(value, list) or len(value) != 2 or not all(map(valid, value)):
                errors.append(key)
        elif key in ('flutter', 'packages'):
            keys = FLUTTER if key == 'flutter' else PACKAGES
            if not isinstance(value, dict):
                errors.append(key)
            else:
                errors.extend(f'{key}.{k}' for k in keys if not valid(value.get(k)))
        elif key == 'fonts':
            if (not isinstance(value, dict) or not value or fp.get('matched') not in value
                    or not all(valid(v) and re.fullmatch('[a-f0-9]{64}', v) for v in value.values())):
                errors.append(key)
        elif not valid(value):
            errors.append(key)
    if not isinstance(fp.get('cpu_model'), str) or not fp['cpu_model'].strip():
        errors.append('cpu_model')  # explicitly unavailable is permitted for this optional value
    return sorted(set(errors))


def pair_status(base, head):
    """Only corresponding sides of this job are comparable; source is NOT a host field."""
    a, b = base['host'], head['host']
    missing = {s: host_issues(h) for s, h in [('base', a), ('head', b)]}
    drift = sorted(k for k in a.keys() | b.keys() if a.get(k) != b.get(k))
    if not base.get('pair_id') or base['pair_id'] != head.get('pair_id'):
        drift.append('pair_id')
    status = 'INSUFFICIENT_EVIDENCE' if any(missing.values()) else 'ENV_MISMATCH' if drift else 'MATCH'
    return dict(status=status, missing=missing, differences=drift,
                source_different=base['source'] != head['source'], pair_id=base.get('pair_id'))


def subject_plan(app):
    """Load each pinned planner separately; its paths and text cache are cwd-relative."""
    previous = Path.cwd()
    try:
        os.chdir(app)
        spec = importlib.util.spec_from_file_location('planner', app / 'tool/bundle_tests.py')
        planner = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(planner)
        solo, bundles = planner.plan()
        plan = {str(p): list(map(str, members)) for p, _, members in bundles}
        plan.update({str(p): [str(p)] for p in solo})
        files = [f for members in plan.values() for f in members]
        check(Counter(files) == Counter(str(p) for p in Path('test').rglob('*_test.dart')
                                        if planner.OUT not in p.parents), 'incomplete or duplicate inventory')
        return dict(plan=plan, weights={f: planner.work(Path(f)) for f in files},
                    files={f: digest(f) for f in files},
                    counts=dict(files=len(files), bundles=len(bundles), solo=len(solo), shards=4))
    finally:
        os.chdir(previous)


def paired_shards(plans):
    """Place connected components of both bundle graphs together. Never split a bundle.

    Even on the pinned trees the planner changes some bundle boundaries, not just order.
    Assigning by bundle ordinal or running --shard N/4 twice would compare different hosts.
    """
    parents = {}

    def root(f):
        parents.setdefault(f, f)
        while parents[f] != f:
            parents[f] = parents[parents[f]]
            f = parents[f]
        return f

    for inv in plans.values():
        members = [f for group in inv['plan'].values() for f in group]
        check(members and Counter(members) == Counter(inv['files'].keys()), 'bad member coverage')
        check(inv['weights'].keys() == inv['files'].keys(), 'bad weights')
        for group in inv['plan'].values():
            check(group, 'empty bundle')
            for f in group:
                parents[root(f)] = root(group[0])
    components = defaultdict(list)
    for f in sorted(parents):
        components[root(f)].append(f)
    costs = Counter()
    for inv in plans.values():
        for group in inv['plan'].values():
            costs[root(group[0])] += 8 + sum(inv['weights'][f] for f in group)
    loads, owner = [0] * 4, {}
    for key in sorted(components, key=lambda k: (-costs[k], components[k])):
        index = loads.index(min(loads))
        loads[index] += costs[key]
        owner[key] = index
    return {side: {t: owner[root(group[0])] for t, group in inv['plan'].items()}
            for side, inv in plans.items()}
