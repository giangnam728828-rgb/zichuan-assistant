#!/usr/bin/env python3
"""Engine changes must not replace the user Linux system or its package database."""
import importlib.util
import io
import json
from pathlib import Path
import re
import subprocess
import sys
import tarfile
import tempfile
import unittest

sys.dont_write_bytecode = True
HERE = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('rtbuild', HERE / 'lib/rtbuild.py')
rtbuild = importlib.util.module_from_spec(spec)
spec.loader.exec_module(rtbuild)


class RuntimeUpgradePackaging(unittest.TestCase):
    def test_system_identity_ignores_engine_versions_and_deb_order(self):
        original = rtbuild.upgrade_descriptor('arm64-v8a', '24.04.5', 'base', ['ca', 'tz'], 'python')
        reordered = rtbuild.upgrade_descriptor('arm64-v8a', '24.04.5', 'base', ['tz', 'ca'], 'python')
        self.assertEqual(original, reordered)
        for abi, base, debs, python in [
            ('x86_64', 'base', ['ca', 'tz'], 'python'),
            ('arm64-v8a', 'other-base', ['ca', 'tz'], 'python'),
            ('arm64-v8a', 'base', ['ca', 'other'], 'python'),
            ('arm64-v8a', 'base', ['ca', 'tz'], 'other-python'),
        ]:
            changed = rtbuild.upgrade_descriptor(abi, '24.04.5', base, debs, python)
            self.assertNotEqual(original['baseId'], changed['baseId'])

    def test_android_and_builder_share_the_exact_non_overlapping_owned_paths(self):
        source = HERE.parent / 'app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/runtime/EngineUpgrade.kt'
        declaration = source.read_text().split('internal val ENGINE_PATHS = listOf(', 1)[1].split('\n)', 1)[0]
        self.assertEqual(rtbuild.ENGINE_PATHS, re.findall(r'"([^"]+)"', declaration))
        for path in rtbuild.ENGINE_PATHS:
            self.assertNotIn(path, ('usr', 'usr/local', 'usr/local/bin', 'opt/python', 'var/lib/dpkg', 'root'))
            self.assertNotIn('..', path.split('/'))
            self.assertFalse(any(other.startswith(path + '/') for other in rtbuild.ENGINE_PATHS if other != path))

    def test_real_assembler_and_manifest_emit_the_same_upgrade_contract(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            def archive(name, files):
                target = root / name
                with tarfile.open(target, 'w:gz') as tar:
                    for path, content in files.items():
                        data = content.encode()
                        entry = tarfile.TarInfo(path)
                        entry.mode = 0o755
                        entry.size = len(data)
                        tar.addfile(entry, io.BytesIO(data))
                return target
            # assemble 会重建 /usr/local/bin 里的命令别名，缺了 JDK 与编译器就会
            # 直接失败；fixture 必须带上它们，否则这里测的不是 upgrade 契约。
            base_files = {'etc/os-release': 'ID=ubuntu\nVERSION_ID="24.04"\n'}
            for tool in ('java', 'javac', 'jar', 'javadoc', 'jarsigner', 'jshell',
                         'jlink', 'jmod', 'javap', 'jpackage'):
                base_files['usr/lib/jvm/java-21-openjdk-arm64/bin/' + tool] = 'jvm'
            for tool in ('gcc-13', 'g++-13', 'cpp-13', 'clang-18', 'clang++-18'):
                base_files['usr/bin/' + tool] = 'cc'
            base = archive('base.tar.gz', base_files)
            node = archive('node.tar.gz', {'node/bin/node': 'node fixture'})
            python = archive('python.tar.gz', {'python/bin/python3': 'python fixture'})
            dsh = root / 'dsh/node_modules/package'
            dsh.mkdir(parents=True)
            (dsh / 'index.js').write_text('engine fixture')
            pnpm = root / 'pnpm/node_modules/pnpm/bin'
            pnpm.mkdir(parents=True)
            (pnpm / 'pnpm.mjs').write_text('pnpm fixture')
            (pnpm / 'pnpx.mjs').write_text('pnpx fixture')
            compatibility = root / 'compatibility.json'
            compatibility.write_text(json.dumps({"schema": 1, "transitions": []}))
            versions = dict(runtimeVersion='test-engine', abi='arm64-v8a', ubuntuVersion='24.04.5',
                            nodeVersion='24', dshVersion='test', pnpmVersion='11', prootVersion='5',
                            tallocVersion='2', androidShmemVersion='0')
            out, report = root / 'rootfs.tar.gz', root / 'report.json'
            subprocess.run([sys.executable, '-I', str(HERE / 'lib/rtbuild.py'), 'assemble',
                            '--abi', 'arm64-v8a', '--base', str(base), '--node', str(node),
                            '--python', str(python), '--dsh-prefix', str(root / 'dsh'),
                            '--compatibility', str(compatibility),
                            '--pnpm-prefix', str(root / 'pnpm'), '--runtime-info', json.dumps(versions),
                            '--out', str(out), '--report', str(report), '--compress', 'gz'], check=True,
                           capture_output=True, text=True)
            with tarfile.open(out, 'r:gz') as tar:
                archived = json.load(tar.extractfile('etc/dsh-app/runtime.json'))
                names = set(tar.getnames())
                self.assertTrue(set(rtbuild.ENGINE_PATHS) <= names)
            jni, manifest = root / 'jni.json', root / 'manifest.json'
            jni.write_text('{}')
            subprocess.run([sys.executable, '-I', str(HERE / 'lib/rtbuild.py'), 'manifest',
                            '--abi', 'arm64-v8a', '--report', str(report), '--jnilibs', str(jni),
                            '--versions', json.dumps(versions), '--out', str(manifest)], check=True,
                           capture_output=True, text=True)
            self.assertEqual(archived['upgrade'], json.loads(report.read_text())['upgrade'])
            self.assertEqual(archived['upgrade'], json.loads(manifest.read_text())['upgrade'])
            # 空白名单时既不能凭空放行，也不能丢字段：Android 端把「字段缺失」
            # 和「列表为空」当成两件事（前者是旧包，后者是本包不放行任何旧基座）。
            self.assertEqual(archived['upgrade']['compatibleFromBaseIds'], [])
            self.assertEqual(archived['baseCompatibility']['osRelease'],
                             {'ID': 'ubuntu', 'VERSION_ID': '24.04'})
            published = json.loads(manifest.read_text())
            self.assertEqual(published['baseCompatibility'], archived['baseCompatibility'])
            self.assertEqual(len(published['build']['compatibilitySha256']), 64)


class RuntimeCompatibilityPolicy(unittest.TestCase):
    """The reviewed whitelist is the only thing that may unblock an old base."""

    OLD = 'a' * 64
    NEW = 'b' * 64
    PYTHON = 'c' * 64

    def row(self, **overrides):
        row = {
            'abi': 'arm64-v8a',
            'fromBaseId': self.OLD,
            'toBaseId': self.NEW,
            'osRelease': {'ID': 'ubuntu', 'VERSION_ID': '24.04'},
            'python3Sha256': self.PYTHON,
        }
        row.update(overrides)
        return row

    def load(self, rows):
        with tempfile.TemporaryDirectory() as temporary:
            path = Path(temporary) / 'compatibility.json'
            path.write_text(json.dumps({'schema': 1, 'transitions': rows}))
            return rtbuild.load_approved_transitions(path)

    def compatibility(self, **overrides):
        value = {
            'osRelease': {'ID': 'ubuntu', 'VERSION_ID': '24.04'},
            'python3Sha256': self.PYTHON,
        }
        value.update(overrides)
        return value

    def test_a_reviewed_transition_is_returned_for_its_exact_target(self):
        approved = self.load([self.row()])
        self.assertEqual(
            rtbuild.approved_compatible_base_ids(approved, 'arm64-v8a', self.NEW, self.compatibility()),
            [self.OLD])

    def test_the_transition_only_applies_to_the_base_id_it_names(self):
        approved = self.load([self.row()])
        with self.assertRaises(SystemExit):
            rtbuild.approved_compatible_base_ids(approved, 'arm64-v8a', 'd' * 64, self.compatibility())

    def test_a_transition_cannot_hide_behind_a_different_ubuntu_or_python(self):
        approved = self.load([self.row()])
        for compatibility in (self.compatibility(osRelease={'ID': 'ubuntu', 'VERSION_ID': '26.04'}),
                              self.compatibility(python3Sha256='e' * 64)):
            with self.assertRaises(SystemExit):
                rtbuild.approved_compatible_base_ids(approved, 'arm64-v8a', self.NEW, compatibility)

    def test_malformed_policy_rows_stop_the_build(self):
        for bad in (
            self.row(abi='armeabi-v7a'),
            self.row(fromBaseId='not-a-hash'),
            self.row(toBaseId=self.OLD),
            self.row(osRelease={'ID': 'ubuntu'}),
            self.row(python3Sha256='short'),
            self.row(abi=None),
        ):
            with self.assertRaises(SystemExit):
                self.load([bad])

    def test_duplicate_and_other_abi_rows_are_kept_apart(self):
        with self.assertRaises(SystemExit):
            self.load([self.row(), self.row()])
        approved = self.load([self.row(abi='x86_64')])
        self.assertEqual(
            rtbuild.approved_compatible_base_ids(approved, 'arm64-v8a', self.NEW, self.compatibility()),
            [])

    def test_an_empty_policy_blocks_every_old_base_without_failing_the_build(self):
        self.assertEqual(
            rtbuild.approved_compatible_base_ids(self.load([]), 'arm64-v8a', self.NEW, self.compatibility()),
            [])


if __name__ == '__main__':
    unittest.main(verbosity=2)
