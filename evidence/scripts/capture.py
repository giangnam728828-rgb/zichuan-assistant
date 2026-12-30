"""Capture actual registration only. No Gates actions, tools, network or input materialization.
Usage: python3 -B scripts/capture.py /absolute/path/to/checkout > plan.json
"""
import ast, fnmatch, hashlib, importlib.util, json, sys
from pathlib import Path

RUNNER = 'tooling/ohos/run-gates.py'
TEST = 'tooling/ohos/tests/run-gates.test.py'
COVERAGE = 'tooling/ohos/gate-coverage.json'
TARGET = '<OUT>/targets/ohos-prefix'
PRODUCER = 'android-targets'

def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def capture(repo):
    repo = Path(repo).resolve()
    spec = importlib.util.spec_from_file_location('actual_runner', repo / RUNNER)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    coverage = json.loads((repo / COVERAGE).read_text())
    text = (repo / RUNNER).read_text()
    lines = text.splitlines()
    calls = {a.lineno: '\n'.join(lines[a.lineno - 1:a.end_lineno]).strip()
             for a in ast.walk(ast.parse(text)) if isinstance(a, ast.Call)
             and isinstance(a.func, ast.Attribute) and a.func.attr in ('run', 'node_tests', 'internal')
             and isinstance(a.func.value, ast.Name) and a.func.value.id == 'g'}
    rows = []
    def norm(v): return str(v).replace(str(repo), '<SRC>')
    def paths(d): return {k: norm(v) for k, v in d.items()}
    class Observe(mod.Gates):
        def __init__(self, args):
            self.source = repo
            self.out = Path('<OUT>')
            self.flutter_source = Path('<FLUTTER_SRC>')
            self.config, self.paths, self.base_env, self.flutter_env = {}, {}, {}, {}
            self.coverage, self.plan = coverage, rows
            self.rows, self.original, self.results, self.covered = [], {}, {}, set()
        def path(self, name, suffix=None): return Path('<IN>') / name / (suffix or '')
        def common(self):
            value = super().common()
            self.injected = paths(value)
            return value
        def internal(self, name, action, *, needs=(), scope='Input preparation'):
            site = sys._getframe(1).f_lineno
            rows.append(dict(label=name, site=site, call=calls[site], kind='internal',
                             action=action.__name__, needs=list(needs), tests=[], scope=scope))
        def run(self, name, argv, *, needs=(), env=None, cwd=None, timeout=180,
                tests=(), scope='Existing repository test', required=()):
            frame = sys._getframe(1)
            node = frame.f_code.co_name == 'node_tests'
            site = (frame.f_back if node else frame).f_lineno
            call = calls[site]
            members = set(tests)
            for pattern, entries in coverage['wrappers'].items():
                if fnmatch.fnmatchcase(name, pattern): members.update(entries)
            row = dict(label=name, site=site, call=call, kind='node_tests' if node else 'run',
                       mode=frame.f_locals['mode'] if node else None, needs=list(needs),
                       tests=sorted(members), explicitTests=list(tests), scope=scope,
                       timeout=timeout, required=list(required))
            rows.append(row)
            # B's observation scope: expand path thunks at registration, NOT after loop exit.
            if not (node or 'g.common' in call or 'gitfile_env' in call or 'prefix()' in call or name == PRODUCER):
                return
            self.injected = {}
            reads = []
            mod.sha = lambda p: reads.append(norm(p)) or 'SHA256(' + norm(p) + ')'
            row['argv'] = [norm(x) for x in (argv() if callable(argv) else argv)]
            row['env'] = paths(env() if callable(env) else env or {})
            row['common'] = self.injected
            row['digestReads'] = reads
            if node:
                extra = frame.f_locals['extra']
                helper = getattr(extra, '__name__', None)
                if helper in ('plugin_contract_env', 'plugin_hmr_env'):
                    row['helper'] = helper
                    row['extra'] = paths(extra())
                    row['imports'] = list(frame.f_locals['imports'])
                    row['host_links'] = frame.f_locals['host_links']
                    row['cwd'] = norm(cwd or self.source)
                    # run():269-272,305-313. Do not capture any inherited host values.
                    row['effectiveKnownEnv'] = dict(PYTHONDONTWRITEBYTECODE='1', LANG='C.UTF-8',
                        LC_ALL='C.UTF-8', TZ='UTC', HOME=f'<OUT>/groups/{name}/home',
                        TMPDIR=f'<OUT>/groups/{name}/tmp', PATH='<IN>/node_root/bin:<inherited PATH>',
                        CXX='<IN>/cxx', **row['env'])
        def finish(self): return 'registration-end'
    mod.Gates = Observe
    saved = sys.argv
    try:
        sys.argv = [RUNNER, '--config', 'registration-only', '--out', str(repo.parent / 'registration-only')]
        if mod.main() != 'registration-end': raise RuntimeError('incomplete registration')
    finally:
        sys.argv = saved
    return {'sha256': {p: sha(repo / p) for p in (RUNNER, TEST, COVERAGE)}, 'rows': rows}

if __name__ == '__main__':
    print(json.dumps(capture(sys.argv[1]), indent=2, ensure_ascii=False))
