#!/usr/bin/env python3
"""Exercise the gate runner with real children, including deceptive exit-zero skips."""
import argparse
import ast
import importlib.util
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[3]
spec = importlib.util.spec_from_file_location('gates', ROOT / 'tooling/ohos/run-gates.py')
gates = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gates)


class SourceInventoryContract(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.base = Path(self.temp.name)
        self.root = self.base / 'source'
        self.root.mkdir()

    def test_ignored_directory_link_remains_ignored_after_target_removal(self):
        target = self.base / 'external-target'
        target.mkdir()
        (target / 'dependency.js').write_text('owned fixture')
        (self.root / 'node_modules').symlink_to(target, target_is_directory=True)
        before = gates.source_files(self.root)
        self.assertEqual(before, {})
        shutil.rmtree(target)
        self.assertEqual(gates.source_files(self.root), before)

    def test_custom_ignored_names_cover_files_and_directory_links(self):
        target = self.base / 'external-target'
        target.mkdir()
        (self.root / 'skip-file').write_text('excluded')
        (self.root / 'skip-link').symlink_to(target, target_is_directory=True)
        ignored = {'skip-file', 'skip-link'}
        self.assertEqual(gates.source_files(self.root, ignored=ignored), {})
        target.rmdir()
        self.assertEqual(gates.source_files(self.root, ignored=ignored), {})

    def test_nonignored_link_identity_and_file_bytes_and_mode_stay_protected(self):
        target = self.base / 'external-target'
        target.mkdir()
        link = self.root / 'source-link'
        link.symlink_to(target, target_is_directory=True)
        source = self.root / 'source.js'
        source.write_text('before')
        source.chmod(0o644)
        before = gates.source_files(self.root)
        self.assertEqual(before['source-link'], {'type': 'symlink', 'target': str(target)})
        target.rmdir()
        self.assertEqual(gates.source_files(self.root), before)
        link.unlink()
        link.symlink_to(self.base / 'other-missing')
        self.assertNotEqual(gates.source_files(self.root)['source-link'], before['source-link'])
        source.write_text('after!')  # Same length: SHA, not size, must detect it.
        self.assertNotEqual(gates.source_files(self.root)['source.js']['sha256'], before['source.js']['sha256'])
        source.write_text('before')
        source.chmod(0o755)
        self.assertNotEqual(gates.source_files(self.root)['source.js']['mode'], before['source.js']['mode'])

    def test_empty_ignored_keeps_build_and_node_modules_source_and_rejects_links(self):
        lib = self.root / 'app/lib'
        (lib / 'build').mkdir(parents=True)
        source = lib / 'build/owned.dart'
        source.write_text('source')
        (lib / 'node_modules').write_text('also source')
        before = gates.source_files(lib, ignored=())
        self.assertEqual(set(before), {'build/owned.dart', 'node_modules'})
        protected = gates.flutter_inputs(self.root)
        self.assertIn('app/lib/build/owned.dart', protected)
        self.assertIn('app/lib/node_modules', protected)
        source.write_text('changed')
        self.assertNotEqual(gates.flutter_inputs(self.root), protected)
        (lib / 'node_modules').unlink()
        target = self.base / 'external-target'
        target.mkdir()
        (lib / 'node_modules').symlink_to(target, target_is_directory=True)
        before = gates.source_files(lib, ignored=())
        with self.assertRaisesRegex(ValueError, 'symlink'):
            gates.flutter_inputs(self.root)
        target.rmdir()
        self.assertEqual(gates.source_files(lib, ignored=()), before)
        with self.assertRaisesRegex(ValueError, 'symlink'):
            gates.flutter_inputs(self.root)


class RunnerContract(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        root = Path(self.temp.name)
        source = root / 'source'
        (source / 'tooling/ohos').mkdir(parents=True)
        (source / 'tooling/ohos/gate-coverage.json').write_text(json.dumps({
            'wrappers': {}, 'historicalOrResearchOnly': {}}))
        for directory in ('app/android', 'app/lib', 'app/test', 'packages/dsh_client/lib', 'packages/dsh_remote/lib'):
            (source / directory).mkdir(parents=True, exist_ok=True)
        (source / 'app/lib/current.dart').write_text('candidate source')
        (source / 'packages/dsh_client/lib/client.dart').write_text('candidate client')
        original = gates.REPOSITORY
        gates.REPOSITORY = source
        self.addCleanup(setattr, gates, 'REPOSITORY', original)
        config = root / 'config.json'
        node = Path(shutil.which('node')).resolve()
        config.write_text(json.dumps({'schema': 1, 'paths': {
            'node_root': str(node.parent.parent), 'cxx': shutil.which('c++')}}))
        self.g = gates.Gates(argparse.Namespace(out=root / 'out', config=config))

    def test_install_record_wire_rejects_absent_or_partial_producer(self):
        path = self.g.out / 'install-record-wire.json'
        with self.assertRaises(gates.Blocked): gates.verify_install_record_wire(path)
        for records in ([], [{'name': 'json'}], [{'name': 'json'}, {'name': 'schema'}]):
            path.write_text(json.dumps(records))
            with self.assertRaises(ValueError): gates.verify_install_record_wire(path)

    def test_flutter_generated_android_files_cannot_pollute_native_identity_tree(self):
        code = "from pathlib import Path; Path('android/local.properties').write_text('sdk.dir=fixture'); p=Path('android/app/src/main/java/GeneratedPluginRegistrant.java'); p.parent.mkdir(parents=True); p.write_text('generated fixture')"
        self.assertTrue(self.g.run('flutter-generator-probe', [sys.executable, '-c', code], cwd=self.g.flutter_source / 'app'))
        self.assertFalse((self.g.source / 'app/android/local.properties').exists())
        self.assertFalse((gates.REPOSITORY / 'app/android/local.properties').exists())
        self.assertTrue((self.g.flutter_source / 'app/android/local.properties').exists())

    def test_flutter_identity_rejects_changed_dart_or_new_test_code(self):
        root = self.g.flutter_source
        current = root / 'app/lib/current.dart'
        current.write_text('older good source')
        with self.assertRaisesRegex(ValueError, 'current.dart'):
            gates.verify_flutter_inputs(root, self.g.flutter_original_inputs)
        current.write_text('candidate source')
        (root / 'app/test/injected.dart').write_text('unexpected test code')
        with self.assertRaisesRegex(ValueError, 'injected.dart'):
            gates.verify_flutter_inputs(root, self.g.flutter_original_inputs)

    def test_flutter_generated_failure_images_are_recorded_without_changing_inputs(self):
        path = self.g.flutter_source / 'app/test/failures/actual.png'
        path.parent.mkdir(); path.write_bytes(b'explicit artifact fixture')
        proof = gates.verify_flutter_inputs(self.g.flutter_source, self.g.flutter_original_inputs)
        self.assertIn('app/test/failures/actual.png', proof['generatedFiles'])
        self.assertEqual(proof['originalInputFilesUnchanged'], len(self.g.flutter_original_inputs))

    def test_flutter_l10n_outputs_can_regenerate_but_other_code_and_missing_outputs_fail(self):
        root = self.g.flutter_source
        path = root / 'app/lib/l10n/gen/app_localizations.dart'
        path.parent.mkdir(parents=True)
        path.write_text('previous generated localization')
        expected = gates.flutter_inputs(root)
        path.write_text('regenerated localization from merged parts')
        proof = gates.verify_flutter_inputs(root, expected)
        self.assertIn('app/lib/l10n/gen/app_localizations.dart', proof['generatedFiles'])
        self.assertEqual(proof['originalInputFilesUnchanged'], len(expected) - 1)
        unexpected = path.with_name('unregistered_generated.dart')
        unexpected.write_text('unexpected executable source')
        with self.assertRaisesRegex(ValueError, 'unregistered_generated.dart'):
            gates.verify_flutter_inputs(root, expected)
        unexpected.unlink()
        path.unlink()
        with self.assertRaisesRegex(ValueError, 'app_localizations.dart'):
            gates.verify_flutter_inputs(root, expected)

    def test_flutter_resolver_cannot_redirect_shared_package_to_an_old_tree(self):
        root = self.g.flutter_source
        config = root / 'app/.dart_tool/package_config.json'; config.parent.mkdir()
        packages = [{'name': 'dsh_app', 'rootUri': '../'},
                    {'name': 'dsh_client', 'rootUri': (root / 'packages/dsh_client').as_uri()},
                    {'name': 'dsh_remote', 'rootUri': (root / 'packages/dsh_remote').as_uri()}]
        for entry in packages: entry['packageUri'] = 'lib/'
        config.write_text(json.dumps({'packages': packages}))
        self.assertEqual(set(gates.verify_flutter_packages(root)), {'dsh_app', 'dsh_client', 'dsh_remote'})
        packages[1]['rootUri'] = (gates.REPOSITORY / 'packages/dsh_client').as_uri()
        config.write_text(json.dumps({'packages': packages}))
        with self.assertRaisesRegex(ValueError, 'escaped Flutter copy: dsh_client'):
            gates.verify_flutter_packages(root)

    def test_flutter_resolver_package_uri_must_select_each_private_lib(self):
        root = self.g.flutter_source
        config = root / 'app/.dart_tool/package_config.json'; config.parent.mkdir()
        packages = [{'name': name, 'rootUri': (root / directory).as_uri(), 'packageUri': 'lib/'}
                    for name, directory in [('dsh_app', 'app'), ('dsh_client', 'packages/dsh_client'),
                                            ('dsh_remote', 'packages/dsh_remote')]]
        for entry in packages:
            for bad in ('test/old-good/', '../old-good/', 'lib/?redirect=1', ''):
                with self.subTest(package=entry['name'], packageUri=bad):
                    entry['packageUri'] = bad
                    config.write_text(json.dumps({'packages': packages}))
                    with self.assertRaisesRegex(ValueError, 'packageUri'):
                        gates.verify_flutter_packages(root)
            entry['packageUri'] = 'lib/'
        config.write_text(json.dumps({'packages': packages}))
        self.assertEqual(len(gates.verify_flutter_packages(root)), 3)
        lib = root / 'packages/dsh_client/lib'
        saved = lib.with_name('saved-lib'); lib.rename(saved)
        lib.symlink_to(saved, target_is_directory=True)
        with self.assertRaisesRegex(ValueError, 'private lib'):
            gates.verify_flutter_packages(root)

    def test_flutter_inputs_reject_untracked_symlink_files_and_directories(self):
        root = self.g.flutter_source
        outside = root.parent / 'outside.dart'; outside.write_text('old good source')
        for relative, target in [('packages/dsh_client/lib/redirect.dart', outside),
                                 ('app/test/redirected-tests', outside.parent),
                                 ('app/lib/build/redirect.dart', outside),
                                 ('app/lib', root / 'packages/dsh_client/lib')]:
            with self.subTest(path=relative):
                link = root / relative
                link.parent.mkdir(parents=True, exist_ok=True)
                saved = link.with_name(link.name + '-original') if link.exists() else None
                if saved is not None: link.rename(saved)
                link.symlink_to(target, target_is_directory=target.is_dir())
                try:
                    with self.assertRaisesRegex(ValueError, 'symlink'):
                        gates.flutter_inputs(root)
                finally:
                    link.unlink()
                    if saved is not None: saved.rename(link)

    def test_skipped_assertions_cannot_make_a_successful_group(self):
        suite = self.g.source / 'skipped.test.mjs'
        suite.write_text("import test from 'node:test'; test('not executed', { skip: true }, () => {});\n")
        self.assertFalse(self.g.run('skipped', ['node', '--test', '--test-reporter=tap', suite]))
        self.assertEqual(self.g.results['skipped'], 'INCOMPLETE')
        self.assertNotEqual(self.g.finish(), 0)

    def test_wrapper_hidden_skip_cannot_pass_on_parent_json_and_exit_zero(self):
        suite = self.g.source / 'wrapped.test.mjs'
        suite.write_text("import test from 'node:test'; test('not executed', { skip: true }, () => {});\n")
        output = self.g.out / 'git-client-marker'
        output.mkdir()
        code = ("import subprocess,json; from pathlib import Path; "
                "r=subprocess.run(['node','--test','--test-reporter=tap'," + repr(str(suite)) + "],capture_output=True,text=True); "
                "Path(" + repr(str(output / 'stdout.log')) + ").write_text(r.stdout); "
                "print(json.dumps({'exitCode':r.returncode,'summary':[v for v in r.stdout.splitlines() if v.startswith('# ')]})); "
                "raise SystemExit(r.returncode)")
        self.assertFalse(self.g.run('git-client-marker', [sys.executable, '-c', code]))
        self.assertEqual(self.g.results['git-client-marker'], 'INCOMPLETE')

    def test_inherited_source_override_cannot_replace_private_candidate(self):
        candidate = gates.REPOSITORY / 'candidate.ets'
        candidate.write_text('broken')
        outside = self.g.out.parent / 'old-good.ets'
        outside.write_text('good')
        with patch.dict(os.environ, {'OHOS_APP_LINKS_SOURCE': str(outside)}):
            actual = gates.Gates(argparse.Namespace(out=self.g.out.parent / 'isolated', config=self.g.args.config))
        code = ("import os; from pathlib import Path; "
                "p=Path(os.environ.get('OHOS_APP_LINKS_SOURCE'," + repr(str(actual.source / 'candidate.ets')) + ")); "
                "raise SystemExit(0 if p.read_text()=='good' else 3)")
        self.assertFalse(actual.run('source-selection', [sys.executable, '-c', code]))
        self.assertNotIn('OHOS_APP_LINKS_SOURCE', actual.base_env)
        self.assertEqual(actual.rows[0]['exitCode'], 3)

    def test_flutter_json_skipped_success_is_incomplete(self):
        # Fixed official test_core reporter fields; this exercises aggregation,
        # not a claim of having run a Flutter engine in this unit fixture.
        events = [{'type': 'testDone', 'testID': 1, 'result': 'success', 'skipped': True, 'hidden': False},
                  {'type': 'done', 'success': True}]
        code = "import json; events=" + repr(events) + "; [print(json.dumps(e)) for e in events]"
        self.assertFalse(self.g.run('flutter-consumers', [sys.executable, '-c', code]))
        self.assertEqual(self.g.results['flutter-consumers'], 'INCOMPLETE')

    def test_scoped_inventory_exit_zero_retains_full_inventory_incomplete(self):
        report = self.g.out / 'dart-bridge-inventory.json'
        report.write_text(json.dumps({'gateStatus': 'PASS_SCOPED', 'fullInventoryStatus': 'INCOMPLETE'}))
        self.assertFalse(self.g.run('dart-bridge-inventory', [sys.executable, '-c', 'raise SystemExit(0)']))
        self.assertEqual(self.g.results['dart-bridge-inventory'], 'INCOMPLETE')
        self.assertEqual(self.g.rows[-1]['inventoryStatus']['gateStatus'], 'PASS_SCOPED')

    def test_failed_prerequisite_blocks_child_without_executing_it(self):
        self.g.run('failed', [sys.executable, '-c', 'raise SystemExit(7)'])
        marker = self.g.out / 'must-not-exist'
        self.g.run('dependent', [sys.executable, '-c', 'from pathlib import Path; Path(' + repr(str(marker)) + ').touch()'], needs=('failed',))
        self.assertEqual(self.g.results['dependent'], 'BLOCKED_NOT_RUN')
        self.assertFalse(marker.exists())
        self.assertEqual(self.g.rows[0]['exitCode'], 7)

    def test_missing_tool_is_not_a_passing_consumer(self):
        self.g.run('dart-consumer', lambda: [self.g.path('dart'), '--version'])
        self.assertEqual(self.g.results['dart-consumer'], 'BLOCKED_NOT_RUN')
        self.assertIsNone(self.g.rows[0]['exitCode'])

    def test_exit_zero_report_without_real_consumer_is_rejected(self):
        diagnostics = self.g.out / 'diagnostics-dart'
        diagnostics.mkdir()
        (diagnostics / 'commands.json').write_text(json.dumps([{'argv': ['node', 'test'], 'exit': 0}]))
        with self.assertRaisesRegex(ValueError, 'actual Dart consumer'):
            gates.verify_dart_consumers(self.g.out)

    def test_diagnostics_cli_requires_dart_before_running_native_work(self):
        result = subprocess.run([sys.executable, str(ROOT / 'runtime/tests/ohos/diagnostics-linux.py'),
            '--node', 'missing-node', '--typescript-prefix', 'missing-ts', '--zlib-addon', 'missing-addon',
            '--output', str(self.g.out / 'must-not-start')], capture_output=True, text=True)
        self.assertEqual(result.returncode, 2)
        self.assertIn('--dart', result.stderr)
        self.assertFalse((self.g.out / 'must-not-start').exists())

    def test_success_keeps_command_and_raw_output(self):
        self.assertTrue(self.g.run('passed', [sys.executable, '-c', "print('actual child output')"]))
        self.assertEqual((self.g.out / 'groups/passed/stdout.log').read_text(), 'actual child output\n')
        self.assertEqual(self.g.finish(), 0)


class ProcMappingContract(unittest.TestCase):
    def fixture(self, procfs_pid=5000):
        status = f'Pid:\t{procfs_pid}\nNSpid:\t{procfs_pid} 7\n'
        stat = f'{procfs_pid} (fixture ) with spaces) S ' + ' '.join(['0'] * 18 + ['42'])
        files = {str(Path(directory) / name): value
                 for directory in ('/proc/self', f'/proc/{procfs_pid}')
                 for name, value in [('status', status), ('stat', stat)]}
        links = {'/proc/self': str(procfs_pid), '/proc/self/ns/pid': 'pid:[123]',
                 f'/proc/{procfs_pid}/ns/pid': 'pid:[123]'}
        return files, links

    def probe(self, files, links, late_change=False):
        reads = 0
        def read(path):
            nonlocal reads
            value = files[str(path)]
            if isinstance(value, Exception): raise value
            if str(path) == '/proc/self/stat':
                reads += 1
                if late_change and reads > 1: return value[:-2] + '43'
            return value
        with patch.object(gates.os, 'getpid', return_value=7), \
                patch.object(gates.os, 'readlink', side_effect=lambda path: links[str(path)]), \
                patch.object(gates.Path, 'read_text', read):
            return gates.verify_proc_mapping()

    def test_equal_and_verified_outer_procfs_pids_are_supported(self):
        for outer in (7, 5000):
            with self.subTest(procfsPid=outer):
                result = self.probe(*self.fixture(outer))
                self.assertEqual(result['processPid'], 7)
                self.assertEqual(result['procSelfPid'], outer)
                self.assertEqual(result['starttime'], 42)
                self.assertEqual(result['pidNamespace'], 'pid:[123]')

    def test_inconsistent_missing_and_unreadable_identity_is_blocked(self):
        cases = [('/proc/self/status', 'Pid: 1\nNSpid: 5000 7\n'),
                 ('/proc/self/status', 'Pid: 5000\nNSpid: 5000 8\n'),
                 ('/proc/self/status', 'Pid: 5000\n'),
                 ('/proc/self/status', 'Pid: 5000\nNSpid: 0 7\n'),
                 ('/proc/self/stat', 'malformed'),
                 ('/proc/self/status', PermissionError('fixture denied')),
                 ('/proc/5000/status', 'Pid: 5001\nNSpid: 5000 7\n')]
        for path, value in cases:
            with self.subTest(path=path, value=str(value)):
                files, links = self.fixture(); files[path] = value
                with self.assertRaises(gates.Blocked): self.probe(files, links)
        for path, value in [('/proc/self', '0'), ('/proc/self', 'not-a-pid'),
                            ('/proc/self/ns/pid', 'invalid'), ('/proc/5000/ns/pid', 'pid:[456]')]:
            with self.subTest(link=path, value=value):
                files, links = self.fixture(); links[path] = value
                with self.assertRaises(gates.Blocked): self.probe(files, links)

    def test_starttime_change_during_observation_is_blocked(self):
        with self.assertRaisesRegex(gates.Blocked, 'identity changed'):
            self.probe(*self.fixture(), late_change=True)


def _record_registration_plan():
    """Stub-record the real run-gates.py registration sequence without executing
    any gate action or internal preparation action. Mirrors the Stage 1
    gate-contract-expansion-repro.py method (recorder replaces g.run/g.node_tests/
    g.internal; Gates.__init__ is stubbed so no external input is touched).
    All class patches are restored afterwards so later contract tests exercise
    the real runner."""
    import argparse as _argparse
    G = gates.Gates
    dummy = Path(tempfile.mkdtemp(prefix='gate-registration-stub-'))
    (dummy / 'src').mkdir()
    coverage = json.loads((ROOT / 'tooling/ohos/gate-coverage.json').read_text())
    originals = {name: G.__dict__.get(name) for name in
                 ('__init__', 'run', 'node_tests', 'internal', 'path', '__getattr__')}
    recorded = []
    try:
        def fake_init(self, args):
            self.args = args; self.out = args.out; self.config = {}
            self.paths = {name: dummy / name for name in (
                'node_root', 'cc', 'cxx', 'pnpm_prefix', 'tinyemu_source_archive',
                'esbuild_prefix', 'typescript_prefix', 'android_pristine', 'prepared',
                'flutter', 'dart', 'java_home', 'sdk', 'fetch_node', 'embedding_har',
                'webview_original', 'native_library_dir')}
            self.base_env = {}; self.flutter_env = {}; self.source = dummy / 'src'
            self.__dict__.update(flutter_source=dummy / 'flutter-src',
                                 flutter_original_inputs={}, original={}, rows=[],
                                 results={}, covered=set(), plan=[], started='stub')
            self.__dict__['coverage'] = coverage
        G.__init__ = fake_init
        G.__getattr__ = lambda self, name: dummy / name
        G.path = lambda self, name, *rest: dummy / name
        def recorder(kind):
            def method(self, *a, **k):
                tests = k.get('tests')
                if tests is None and kind == 'node_tests' and len(a) > 1:
                    tests = a[1]
                label = a[0] if a else k.get('name')
                extra = k.get('extra')
                if getattr(extra, '__name__', None) in ('plugin_contract_env', 'plugin_hmr_env'):
                    plugin_prefix = extra().get('DSH_PREFIX') == str(self.out / 'targets/ohos-prefix')
                else:
                    plugin_prefix = False
                recorded.append({'site': sys._getframe(1).f_lineno, 'kind': kind,
                                 'label': str(label), 'mode': k.get('mode', 'plain'),
                                 'plugin_prefix': plugin_prefix,
                                 'needs': sorted(map(str, k.get('needs') or ())),
                                 'tests': sorted(map(str, tests or ()))})
            return method
        G.run = recorder('run'); G.node_tests = recorder('node_tests')
        G.internal = recorder('internal')
        argv = sys.argv
        sys.argv = ['run-gates.py', '--config', str(ROOT / 'tooling/ohos/gate-inputs.example.json'),
                    '--out', str(dummy / 'out')]
        (dummy / 'out').mkdir()
        try:
            gates.main()
        except Exception:
            pass  # registration completes; run-phase stub errors are expected
        finally:
            sys.argv = argv
    finally:
        for name, value in originals.items():
            if value is None:
                if hasattr(G, name):
                    delattr(G, name)
            else:
                setattr(G, name, value)
    return recorded


STAGE2_PREFIX_CONSUMER_GROUPS = [
    'git-client-marker',
    'git-client-strict',
    'git-oracle-marker',
    'git-oracle-strict',
    'git-semantics-marker',
    'git-semantics-strict',
    'git-worker-marker',
    'git-worker-strict',
    'host-startup',
    'lifecycle-budget-marker',
    'lifecycle-crash',
    'lifecycle-engine-marker',
    'lifecycle-freeze',
    'lifecycle-host-http',
    'lifecycle-platform',
    'lifecycle-tool-budgets-marker',
    'lifecycle-transport-marker',
    'measurement-helpers',
    'net-body-types-marker',
    'net-body-types-strict',
    'net-bootstrap',
    'net-test-dispatcher-errors',
    'net-test-integration',
    'process-extra-marker',
    'process-extra-strict',
    'process-test',
    'process-test-roots',
    'publication-capabilities-route',
    'publication-fuse-jit',
    'publication-fuse-strict',
    'publication-installed-marker',
    'publication-installed-strict',
    'publication-kill',
    'publication-scanners',
]

STAGE2_ORIGINAL_EDGE_GROUPS = [
    'api-gateway-idle-jitless',
    'api-gateway-idle-plain',
    'attachment-cache-proof-sim',
    'attachment-cache-proof-strict',
    'attachment-diagnostic-plain',
    'attachment-diagnostic-strict',
    'attachment-image-cache-sim',
    'attachment-image-cache-strict',
    'background-admission-marker',
    'background-admission-strict',
    'background-agent-marker',
    'background-agent-strict',
    'background-native-contract-marker',
    'background-native-contract-strict',
    'background-owner-before-marker',
    'background-owner-before-strict',
    'background-protocol-marker',
    'background-protocol-strict',
    'client-hmr-idle-jitless',
    'client-hmr-idle-plain',
    'command-router-plain',
    'command-router-strict',
    'cordis-catalog-lazy-jitless',
    'cordis-catalog-lazy-plain',
    'discovery-response-cleanup-jitless',
    'discovery-response-cleanup-plain',
    'file-upload-resolver',
    'forge-github-unavailable',
    'hap-native-paths',
    'jobs-active-jitless',
    'jobs-active-plain',
    'lifecycle-idle-jitless',
    'lifecycle-idle-plain',
    'linux-app-control-plain',
    'linux-app-control-strict',
    'linux-off-retirement-plain',
    'linux-off-retirement-strict',
    'linux-routed-disposal-plain',
    'linux-routed-disposal-strict',
    'linux-wake-retirement-plain',
    'linux-wake-retirement-strict',
    'liveshare-owner-unavailable',
    'market-git-unavailable',
    'mcp-linux-r7-full',
    'mcp-linux-r7-optional-profile',
    'mcp-start-close-jitless',
    'mcp-start-close-plain',
    'mcp-stdio-plugin-jitless',
    'mcp-stdio-plugin-plain',
    'native-loader',
    'native-protocol-android',
    'native-protocol-ohos',
    'ohos-test-helpers',
    'piai-empty-models-jitless',
    'piai-empty-models-plain',
    'piai-text-preabort-jitless',
    'piai-text-preabort-plain',
    'plugin-install-refusal-control',
    'plugin-install-refusal-ohos',
    'plugin-registry-refusal-control',
    'plugin-registry-refusal-ohos',
    'provider-body-timeout',
    'publication-platform',
    'route-guard-android',
    'route-guard-ohos',
    'schedule-contract',
    'session-resource-cleanup',
    'shared-suite-android',
    'shared-suite-ohos',
    'skill-root-events-jitless',
    'skill-root-events-plain',
    'web-converter-lazy-jitless',
    'web-converter-lazy-plain',
]

STAGE2_NON_CONSUMER_GROUPS = [
    'arkts-compatibility',
    'authorized-workspaces',
    'build-bash',
    'build-regex',
    'composition-import-audit',
    'composition-import-seams',
    'composition-required',
    'deletion-core',
    'deletion-directory-sync',
    'deletion-publication',
    'diagnostic-cancel-wire',
    'ets-channels',
    'ets-runtime-tooling',
    'host-link-fixture',
    'islands-channel',
    'launch-clip',
    'lifecycle-budget-strict',
    'lifecycle-engine-strict',
    'lifecycle-explicit-resume-marker',
    'lifecycle-explicit-resume-strict',
    'lifecycle-independent-activity-jitless',
    'lifecycle-independent-activity-plain',
    'lifecycle-jobs-retirement-jitless',
    'lifecycle-jobs-retirement-plain',
    'lifecycle-journal-marker',
    'lifecycle-journal-strict',
    'lifecycle-native-reader-jitless',
    'lifecycle-native-reader-plain',
    'lifecycle-tool-budgets-strict',
    'lifecycle-transport-strict',
    'linux-activity-jitless',
    'linux-activity-plain',
    'linux-base-download-jit',
    'linux-base-download-strict',
    'linux-guest-environment-plain',
    'linux-guest-environment-strict',
    'linux-instance-process',
    'linux-job-diagnostics',
    'linux-prepare-images-jit',
    'linux-prepare-images-strict',
    'linux-proxy-fixture',
    'linux-proxy-policy-plain',
    'linux-proxy-policy-strict',
    'linux-resume-witness',
    'net-test',
    'net-test-proxy-env',
    'node-fetch-build',
    'node-fetch-jitless',
    'node-fetch-plain',
    'phone-bridge-marker',
    'phone-bridge-strict',
    'phone-calendar-all-day-marker',
    'phone-calendar-all-day-strict',
    'phone-callback-marker',
    'phone-callback-strict',
    'phone-effects-marker',
    'phone-effects-strict',
    'phone-folder-permission',
    'phone-http-marker',
    'phone-http-strict',
    'phone-plugin-owner-marker',
    'phone-plugin-owner-strict',
    'phone-reminders-marker',
    'phone-reminders-strict',
    'plugin-archive-jitless',
    'plugin-archive-plain',
    'plugin-graph-jitless',
    'plugin-graph-plain',
    'plugin-store-recovery-jitless',
    'plugin-store-recovery-plain',
    'publication-lock-marker',
    'publication-lock-strict',
    'publication-marker',
    'publication-native-boundaries',
    'publication-strict',
    'publication-xattr-marker',
    'publication-xattr-strict',
    'python-backend',
    'python-loader',
    'rg-gitfile-jit',
    'rg-gitfile-record',
    'rg-gitfile-strict',
    'rg-oracle-marker',
    'rg-oracle-strict',
    'runtime-archive-copy-jitless',
    'runtime-archive-copy-plain',
    'runtime-capabilities-marker',
    'runtime-capabilities-strict',
    'scan-channel',
    'secrets-picker-jitless',
    'secrets-picker-plain',
    'sim-contract',
    'spawn-boundary',
    'webview-security',
    'workspace-cp-private-jitless',
    'workspace-cp-private-plain',
    'workspace-native-snapshot',
    'workspace-shell-jitless',
    'workspace-shell-plain',
]
STAGE2_ARTIFACT_CONSUMER_GROUPS = ['output-utf8', 'grep-description-jit', 'grep-description-strict', 'grep-description-android-old-env', 'grep-description-linux-old-env', 'grep-description-openharmony-no-marker']
# Outside the 133 common-env groups. These read DSH_PREFIX in the test,
# plugin-package-harness.mjs or a spawned actor, not merely via injection.
STAGE2_EXTRA_PREFIX_READERS = [
    'plugin-effect-dispose',
    'plugin-generation-boundaries-plain',
    'plugin-generation-boundaries-strict',
    'plugin-generation-reinstall',
    'plugin-hmr-remove-failure',
    'plugin-hmr-restart',
    'plugin-hmr-update',
    'plugin-hmr-write-failure',
    'plugin-installer-sim',
    'plugin-installer-strict',
    'plugin-internal-workers',
    'plugin-linkless-resolution-sim',
    'plugin-linkless-resolution-strict',
    'plugin-linkless-worker',
    'plugin-locale-bom',
    'plugin-market-capabilities-native',
    'plugin-package-lifecycle',
    'plugin-profile-recovery',
    'plugin-registry-fallback',
    'plugin-write-failure',
]


class Stage2DependencyClosureContract(unittest.TestCase):
    """Stage 2 (ZA-P0-PR5-STAGE2-DEPENDENCY-001): every group whose environment or
    argv reaches <out>/targets/ohos-prefix must declare android-targets explicitly.
    Registration order must never be the only guarantee that producer output exists."""

    @classmethod
    def setUpClass(cls):
        cls.recorded = _record_registration_plan()
        cls.plan = {r['label']: r for r in cls.recorded}

    def _needs(self, label):
        return self.plan[label]['needs']

    def test_registration_covers_all_plan_labels_without_duplicates(self):
        labels = [r['label'] for r in self.recorded]
        self.assertEqual(len(labels), 460, sorted(
            l for l, n in __import__('collections').Counter(labels).items() if n > 1))
        self.assertEqual(len(set(labels)), 460)

    def test_stage2_prefix_consumers_declare_android_targets_directly(self):
        consumers = (STAGE2_PREFIX_CONSUMER_GROUPS + STAGE2_ARTIFACT_CONSUMER_GROUPS
                     + STAGE2_EXTRA_PREFIX_READERS)
        missing = [g for g in consumers if 'android-targets' not in self._needs(g)]
        self.assertEqual(missing, [])

    def test_plugin_prefix_registrations_match_audited_readers(self):
        # A new helper user requires semantic review, not an automatic edge.
        observed = [r['label'] for r in self.recorded if r['plugin_prefix']]
        self.assertCountEqual(observed, STAGE2_EXTRA_PREFIX_READERS)
        self.assertTrue(set(observed).isdisjoint(STAGE2_PREFIX_CONSUMER_GROUPS + STAGE2_NON_CONSUMER_GROUPS))
        for stem, modes in [('plugin-generation-boundaries', ('strict', 'plain')),
                            ('plugin-installer', ('sim', 'strict')),
                            ('plugin-linkless-resolution', ('sim', 'strict'))]:
            script = 'runtime/tests/ohos/' + stem + '.test.mjs'
            rows = [r for r in self.recorded if script in r['tests']]
            self.assertCountEqual([(r['label'], r['mode']) for r in rows],
                                  [(stem + '-' + mode, mode) for mode in modes])
            for row in rows:
                self.assertTrue(row['plugin_prefix'], row['label'])
                self.assertIn('ohos-test-helpers', row['needs'])
                self.assertIn('android-targets', row['needs'])

    def test_confirmed_non_consumers_do_not_declare_android_targets(self):
        """FIX-001: injection of common() env vars is NOT consumption. Groups whose
        test files, executed scripts, and transitively imported modules contain no
        read of the four target-prefix variables and no prefix()/argv path access
        must not carry the android-targets edge."""
        offenders = [g for g in STAGE2_NON_CONSUMER_GROUPS
                     if 'android-targets' in self._needs(g)]
        self.assertEqual(offenders, [])

    def test_rg_inputs_declares_android_targets_directly(self):
        self.assertIn('android-targets', self._needs('rg-inputs'))

    def test_structural_invariant_every_prefix_referencing_group_declares_producer(self):
        """Any registration whose argv/env reaches targets/ohos-prefix directly, or
        whose env VALUE is the target prefix, must carry the direct android-targets
        edge. Blanket g.common() injection alone does NOT imply consumption (tests
        that never read those paths must not gain dependencies mechanically), so the
        audit-confirmed embedded lists carry that part of the contract."""
        source_text = (ROOT / 'tooling/ohos/run-gates.py').read_text()
        tree = ast.parse(source_text)
        literal, positional = {}, []
        for node in ast.walk(tree):
            if isinstance(node, ast.Call) and isinstance(node.func, ast.Attribute) \
                    and node.func.attr in ('run', 'node_tests', 'internal'):
                if node.args and isinstance(node.args[0], ast.Constant):
                    literal[str(node.args[0].value)] = node
                else:
                    positional.append(node)
        embedded = (set(STAGE2_PREFIX_CONSUMER_GROUPS) | set(STAGE2_ARTIFACT_CONSUMER_GROUPS)
                    | set(STAGE2_EXTRA_PREFIX_READERS) | {'rg-inputs'})
        # Resolve loop labels at their actual call site. Only audited modes may be
        # inferred this way: a single site can select different paths per mode.
        dynamic_sites = {node.lineno: node for node in positional}
        registrations = dict(literal)
        for row in self.recorded:
            if row['site'] in dynamic_sites and row['label'] in embedded:
                registrations[row['label']] = dynamic_sites[row['site']]

        def consumer_reason(node, label=None):
            segment = ast.get_source_segment(source_text, node) or ''
            env_kw = next((k for k in node.keywords if k.arg == 'env'), None)
            env_seg = ast.get_source_segment(source_text, env_kw.value) if env_kw else ''
            if 'prefix()' in segment or 'targets/ohos-prefix' in segment:
                return 'argv/extra references targets/ohos-prefix'
            if label in embedded:
                return 'audit-confirmed Stage 2 consumer list'
            return None
        violators, covered = [], set()
        for label, node in registrations.items():
            reason = consumer_reason(node, label)
            if reason:
                covered.add(label)
                if 'android-targets' not in self._needs(label):
                    violators.append((label, reason))
        self.assertEqual(violators, [])
        scanned = covered & literal.keys()
        self.assertTrue(scanned)
        self.assertEqual(embedded - covered, set())
        # Exact edge-set equality: the android-targets edge exists exactly for the
        # audit-verified consumers plus the groups whose ORIGINAL contract already
        # declared it (outside the 133 common-env scope). No mechanical additions.
        preexisting = set(STAGE2_ORIGINAL_EDGE_GROUPS)
        expected_edges = embedded | preexisting
        actual_edges = {label for label in self.plan if 'android-targets' in self._needs(label)}
        self.assertEqual(actual_edges, expected_edges,
                         sorted(actual_edges ^ expected_edges))

    def test_needs_targets_exist_and_no_self_dependency(self):
        bad = [(label, need) for label in self.plan for need in self._needs(label)
               if need not in self.plan]
        self.assertEqual(bad, [])
        self_dep = [label for label in self.plan if label in self._needs(label)]
        self.assertEqual(self_dep, [])

    def test_dependency_graph_is_acyclic(self):
        WHITE, GRAY, BLACK = 0, 1, 2
        color = {label: WHITE for label in self.plan}
        cycles = []
        old_limit = sys.getrecursionlimit()
        sys.setrecursionlimit(10000)
        try:
            def visit(node, stack):
                color[node] = GRAY; stack.append(node)
                for need in self._needs(node):
                    if color[need] == GRAY:
                        cycles.append(stack + [need])
                    elif color[need] == WHITE:
                        visit(need, stack)
                stack.pop(); color[node] = BLACK
            for label in self.plan:
                if color[label] == WHITE:
                    visit(label, [])
        finally:
            sys.setrecursionlimit(old_limit)
        self.assertEqual(cycles, [])

    def _gate(self, name):
        """Minimal Gates instance mirroring RunnerContract.setUp (real node, stub paths)."""
        root = Path(name)
        source = root / 'source'
        (source / 'tooling/ohos').mkdir(parents=True)
        (source / 'tooling/ohos/gate-coverage.json').write_text(
            json.dumps({'wrappers': {}, 'historicalOrResearchOnly': {}}))
        for directory in ('app/android', 'app/lib', 'app/test', 'packages/dsh_client/lib',
                          'packages/dsh_remote/lib'):
            (source / directory).mkdir(parents=True, exist_ok=True)
        (source / 'app/lib/current.dart').write_text('candidate source')
        (source / 'packages/dsh_client/lib/client.dart').write_text('candidate client')
        original = gates.REPOSITORY
        gates.REPOSITORY = source
        self.addCleanup(setattr, gates, 'REPOSITORY', original)
        config = root / 'config.json'
        node = Path(shutil.which('node')).resolve()
        config.write_text(json.dumps({'schema': 1, 'paths': {
            'node_root': str(node.parent.parent), 'cxx': shutil.which('c++')}}))
        return gates.Gates(argparse.Namespace(out=root / 'out', config=config))

    def test_producer_failure_blocks_consumer_without_executing_it(self):
        temp = tempfile.TemporaryDirectory(); self.addCleanup(temp.cleanup)
        g = self._gate(temp.name)
        g.run('android-targets', [sys.executable, '-c', 'raise SystemExit(7)'])
        marker = g.out / 'consumer-must-not-run'
        consumer = [sys.executable, '-c',
                    'from pathlib import Path; Path(' + repr(str(marker)) + ').touch()']
        g.run('prefix-consumer', consumer, env=g.common, needs=('android-targets',))
        self.assertEqual(g.results['android-targets'], 'FAIL')
        self.assertEqual(g.results['prefix-consumer'], 'BLOCKED_NOT_RUN')
        self.assertIsNone(g.rows[1]['exitCode'])
        self.assertFalse(marker.exists())
        self.assertIn('android-targets', g.rows[1]['dependencies'])

    def test_missing_producer_record_is_blocked_not_pass(self):
        temp = tempfile.TemporaryDirectory(); self.addCleanup(temp.cleanup)
        g = self._gate(temp.name)
        g.run('prefix-consumer', [sys.executable, '-c', "print('must not run')"],
              env=g.common, needs=('android-targets',))
        self.assertEqual(g.results['prefix-consumer'], 'BLOCKED_NOT_RUN')
        self.assertFalse((g.out / 'groups/prefix-consumer/stdout.log').exists())


if __name__ == '__main__':
    unittest.main()
