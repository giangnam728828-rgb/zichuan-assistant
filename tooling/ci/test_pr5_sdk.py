"""Offline SDK input checks. No substitute SDK, network, Flutter or mutable Git checkouts."""
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import pr5_flutter_sdk as sdk


class ReferenceTest(unittest.TestCase):
    def scan(self, text):
        names = {f'{sdk.SDK}/{p}' for p in ('schema/view.schema.json', 'test/parity/inputs.json',
                                             'lib/view-check.js', 'test/style-parity.mjs')}
        return sdk._references('app/test/support.dart', text, names, sdk._directories(names))

    def test_current_directory_interpolation_and_non_file_arguments(self):
        text = '''// File('../sdk/not-required')
final kit = Directory('${Directory.current.path}/../sdk/plugin-kit');
final dir = Directory("${kit.path}/test/parity");
File('${dir.path}/inputs.json');
Uri.file('${kit.path}/lib/view-check.js');
Process.runSync('node', ['${kit.path}/test/style-parity.mjs']);
File('../sdk/plugin-kit/schema/view.schema.json');'''
        refs = self.scan(text)
        self.assertEqual([r['line'] for r in refs], list(range(2, 8)))
        self.assertEqual([r['kind'] for r in refs], ['directory'] * 2 + ['file'] * 4)
        self.assertEqual([r['path'] for r in refs], [sdk.SDK, f'{sdk.SDK}/test/parity',
                         f'{sdk.SDK}/test/parity/inputs.json', f'{sdk.SDK}/lib/view-check.js',
                         f'{sdk.SDK}/test/style-parity.mjs', f'{sdk.SDK}/schema/view.schema.json'])

    def test_string_alias_raw_string_and_comments(self):
        refs = self.scan('''/* '../sdk/missing' */
const root = r'../sdk/plugin-kit';
File('$root/schema/view.schema.json');
File("${root}/schema/view.schema.json");''')
        self.assertEqual(len(refs), 3)
        self.assertEqual(refs[1]['path'], refs[2]['path'])

    def test_missing_or_dynamic_interpolated_child_fails_at_use_site(self):
        for path in ('unknown.json', 'inputs.$ext', '${resolve()}', '../lib/view-check.js'):
            with self.subTest(path=path), self.assertRaisesRegex(ValueError, 'support.dart:2:'):
                self.scan("final dir = Directory('../sdk/plugin-kit/test/parity');\n"
                          "File('${dir.path}/" + path + "');")

    def test_wrong_kind_or_outside_inventory(self):
        for expr in ("File('../sdk/plugin-kit')", "Directory('../sdk/plugin-kit/lib/view-check.js')",
                     "File('../sdk/elsewhere')", "File('/other/../sdk/plugin-kit/lib/view-check.js')"):
            with self.subTest(expr=expr), self.assertRaisesRegex(ValueError, 'SDK'):
                self.scan(expr)


class DiskTest(unittest.TestCase):
    # Exercise the generic disk verifier on one ordinary text blob, not an SDK checkout.
    name = 'fixtures/sample.txt'
    index = {name: ('100644', 'ce013625030ba8dba906f756967f9e9ca394464a')}  # git hash-object of hello\n

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        for side in sdk.SUBJECTS:
            path = self.root / side / self.name
            path.parent.mkdir(parents=True)
            path.write_bytes(b'hello\n')
        self.base = self.root / 'base' / self.name
        self.head = self.root / 'head' / self.name

    def verify(self):
        sdk._check_copies(self.root, self.index, dict.fromkeys(self.index, b'hello\n'))

    def test_checks_git_blob_and_exact_bytes_on_both_sides(self):
        self.verify()
        with self.assertRaisesRegex(ValueError, 'bytes differ'):
            sdk._check_copies(self.root, self.index, {self.name: b'hello\r\n'})
        self.head.write_bytes(b'hello\r\n')
        with self.assertRaisesRegex(ValueError, 'head: Git blob SHA mismatch'):
            self.verify()
        self.base.write_bytes(b'HELLO\n')
        with self.assertRaisesRegex(ValueError, 'base: Git blob SHA mismatch'):
            self.verify()

    def test_missing_unreferenced_file(self):
        self.index = {**self.index, 'fixtures/other.txt': self.index[self.name]}
        with self.assertRaisesRegex(ValueError, 'missing .*other.txt'):
            self.verify()

    def test_unexpected_ignored_or_empty_directory(self):
        (self.head.parent / '.extra').mkdir()
        with self.assertRaisesRegex(ValueError, 'head: unexpected fixtures/.extra'):
            self.verify()

    def test_exec_bit(self):
        self.base.chmod(0o700)
        with self.assertRaisesRegex(ValueError, 'wrong mode'):
            self.verify()

    def test_symlink_is_not_a_copy(self):
        link = self.head.parent / 'linked.txt'
        link.symlink_to(self.base)
        self.index = {**self.index, 'fixtures/linked.txt': self.index[self.name]}
        (self.base.parent / 'linked.txt').write_bytes(b'hello\n')
        with self.assertRaisesRegex(ValueError, 'head: missing or linked file'):
            self.verify()

    def test_hardlink_is_not_a_copy(self):
        (self.head.parent / 'other.txt').hardlink_to(self.base)
        with self.assertRaisesRegex(ValueError, 'base: hard-linked'):
            self.verify()


class ContractTest(unittest.TestCase):
    def test_no_source_never_falls_back_or_writes(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            with self.assertRaisesRegex(ValueError, 'sdk-source'):
                sdk.prepare(root)
            self.assertEqual(list(root.iterdir()), [])

    def test_root_tree_is_not_the_plugin_kit_tree(self):
        ids = [sdk.IDENTITY[k] for k in ('commit', 'plugin_kit_tree', 'tree')]
        with patch.object(sdk, '_checkout', return_value=ids), self.assertRaisesRegex(ValueError, 'tree mismatch'):
            sdk.prepare(Path.cwd())

    def test_mandatory_blobs_alone_do_not_attest_a_complete_sdk(self):
        rows = [dict(path=p, git_blob_sha=oid) for p, oid in sdk.BLOBS.items()]
        manifest = dict(**sdk.IDENTITY, files=rows, scan={})
        with self.assertRaisesRegex(ValueError, 'inventory or SHA-256'):
            sdk.validate_manifest(manifest)
        rows[0]['git_blob_sha'] = 'a' * 64
        with self.assertRaisesRegex(ValueError, 'Git blob SHA .*controls-inputs'):
            sdk.verify(Path.cwd(), manifest)

    def test_rejects_wrong_checkout_identity_before_using_files(self):
        for field in sdk.IDENTITY:
            with self.subTest(field=field), self.assertRaisesRegex(ValueError, 'wrong SDK ' + field):
                sdk.validate_manifest({**sdk.IDENTITY, field: 'other', 'files': [], 'scan': {}})


if __name__ == '__main__':
    unittest.main()
