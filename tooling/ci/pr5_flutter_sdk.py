"""Pinned, offline PR5 SDK input. The workflow owns checkout and BLOCKED_SETUP reporting.

prepare() and verify() take the directory containing sdk-source/, base/ and head/.
validate_manifest() is also usable by Compare without any of those checkouts.
"""
import hashlib
import json
import os
import re
import shutil
import stat
import subprocess
from pathlib import Path

from pr5_flutter_events import check


SDK = 'sdk/plugin-kit'
IDENTITY = dict(repository='giangnam728828-rgb/dsh-Go', source=SDK,
                commit='a5fa6738f9c430c3d6a356c12f4a5823c5eadd63',
                tree='ef126d34f640e492f06ed6326453cab06b929235',  # root, NOT plugin-kit
                plugin_kit_tree='f3f2f30b33757a554917c16af5d5627cd6dbce6c')
BLOBS = {
    f'{SDK}/test/parity/controls-inputs.json': '4b5676674dc138ef4edf9d45272a4cc859c73f18',
    f'{SDK}/test/parity/controls-expected.json': 'd942885c189919bb97154cef17fef2ea2b03e046',
    f'{SDK}/schema/view.schema.json': '06a4049feefc5114a10e107128493c99a98825f9',
    f'{SDK}/package.json': 'e477c63b12205f86766c6e8425ee1cb3e37b5ce7',
}
SUBJECTS = {
    'base': ('f567728ac489115953ed7f110d2c3c39caaea68f', '54bce9d96b25fc2c09eb590bba128510775830cf'),
    'head': ('e1b0e21c9b7fe5c8b2c0cbcfed18e57d3047c654', '3f7963e6412a7719ac05c4cf80e6f72b43fe1e5b'),
}
# Independent Compare anchors for these exact trees. Canonical JSON, in path order:
# 76 actual files (including modes, Git blob IDs, lengths and SHA-256); 14 reviewed
# use sites in six tests on each side (including four directory references).
FILES_SHA256 = 'd6de8c986a3238d8e9c961c39c1a5ea8c06095abb9af5a57f4b121a39a8847ce'
REFERENCES_SHA256 = '799d6a0b94867b393f3d3df1b7e6af689bea0af581dc0bc05234635a3d8830bd'


def _fingerprint(rows):
    return hashlib.sha256(json.dumps(rows, sort_keys=True, separators=(',', ':')).encode()).hexdigest()


def validate_manifest(manifest: dict) -> None:
    """Validate even non-mandatory file hashes and individual Dart use sites offline."""
    check(isinstance(manifest, dict) and manifest.keys() == IDENTITY.keys() | {'files', 'scan'},
          'SDK manifest fields missing or unexpected')
    for key, expected in IDENTITY.items():
        check(manifest[key] == expected, f'wrong SDK {key}')
    files = manifest['files']
    check(isinstance(files, list) and all(isinstance(f, dict) for f in files), 'invalid SDK files')
    for path, oid in BLOBS.items():
        matches = [f.get('git_blob_sha') for f in files if f.get('path') == path]
        check(matches == [oid], f'missing or wrong Git blob SHA for {path}')
    check(_fingerprint(files) == FILES_SHA256, 'SDK file inventory or SHA-256 mismatch')
    scan = manifest['scan']
    check(isinstance(scan, dict) and scan.keys() == SUBJECTS.keys(), 'missing SDK test scan')
    for side, (commit, tree) in SUBJECTS.items():
        row = scan[side]
        check(isinstance(row, dict) and row.keys() == {'app_commit', 'test_tree', 'dart_files', 'references'}
              and row['app_commit'] == commit and row['test_tree'] == tree and row['dart_files'] == 1410,
              f'{side}: wrong or incomplete SDK test inventory')
        check(_fingerprint(row['references']) == REFERENCES_SHA256,
              f'{side}: incomplete or changed SDK references')


def _git(repo, *args):
    try:
        return subprocess.check_output(['git', '--no-replace-objects', *args], cwd=repo, timeout=60,
                                       stderr=subprocess.DEVNULL, env=dict(os.environ, GIT_NO_LAZY_FETCH='1',
                                                                         GIT_OPTIONAL_LOCKS='0')).decode()
    except (OSError, subprocess.SubprocessError) as exc:
        raise ValueError(f'{repo.name}: SDK checkout inspection failed: git {args[0]}') from exc


def _checkout(repo, *refs):
    check(not repo.is_symlink() and repo.is_dir(), f'missing or linked checkout: {repo.name}')
    root, *ids = _git(repo, 'rev-parse', '--show-toplevel', *refs).splitlines()
    check(Path(root) == repo, f'{repo.name}: not an independent checkout')
    return tuple(ids)


def _index(repo, prefix, suffix=''):
    # HEAD, not the worktree/index: a sparse checkout must not silently lose tests.
    entries = {}
    for record in _git(repo, 'ls-tree', '-rz', 'HEAD', '--', prefix).split('\0'):
        if not record:
            continue
        metadata, name = record.split('\t', 1)
        mode, kind, oid = metadata.split()
        check(kind == 'blob' and mode in ('100644', '100755') and name.startswith(prefix + '/')
              and '..' not in Path(name).parts, f'{repo.name}: invalid Git entry {name}')
        if name.endswith(suffix):
            entries[name] = mode, oid
    check(entries, f'{repo.name}: empty {prefix} inventory')
    return entries


def _directories(entries):
    return {p.as_posix() for name in entries for p in Path(name).parents if p != Path('.')}


def _read_files(repo, entries, *, complete=False):
    directories = _directories(entries)
    for name in sorted(directories):
        path = repo / name
        check(not path.is_symlink() and path.is_dir(), f'{repo.name}: missing or linked directory {name}')
    if complete:
        # Include ignored/dot files, extra empty directories and dangling links.
        for name in sorted(directories - {'sdk'}):
            for child in (repo / name).iterdir():
                relative = child.relative_to(repo).as_posix()
                check(relative in entries or relative in directories, f'{repo.name}: unexpected {relative}')
    for name, (mode, oid) in sorted(entries.items()):
        path = repo / name
        check(not path.is_symlink() and path.is_file(), f'{repo.name}: missing or linked file {name}')
        info = path.stat()
        check(bool(info.st_mode & stat.S_IXUSR) == (mode == '100755'), f'{repo.name}: wrong mode: {name}')
        if complete:
            check(info.st_nlink == 1, f'{repo.name}: hard-linked SDK input: {name}')
        data = path.read_bytes()
        # Git hashes the object header as well. SHA-256 below hashes only file bytes.
        actual = hashlib.sha1(b'blob %d\0' % len(data) + data).hexdigest()
        check(actual == oid, f'{repo.name}: Git blob SHA mismatch: {name} ({actual} != {oid})')
        yield name, data


# This is a deliberately bounded scanner for the fixed Dart sources, not an
# evaluator. Resolve Directory variables locally, including strings passed to
# Node and Uri.file, not just File constructors. Never expand a dynamic suffix
# to a glob. The reviewed use-site digest also guards against missed matches.
LITERAL = re.compile(r'''//[^\n]*|/\*.*?\*/|(?P<raw>\br)?(?P<q>['"])(?P<s>(?:\\.|(?!(?P=q))[^\\\n])*)(?P=q)''', re.S)
ALIAS = re.compile(r'\$(?:\{(\w+(?:\.path)?)\}|(\w+))')


def _references(test, text, files, directories):
    aliases, refs = {}, []
    if '../sdk/' not in text:
        return refs
    for token in LITERAL.finditer(text):
        value = token['s']
        if not value:
            continue
        if not token['raw']:
            value = value.removeprefix('${Directory.current.path}/')
            alias = ALIAS.match(value)
            if alias and (key := alias[1] or alias[2]) in aliases:
                value = aliases[key] + value[alias.end():]
        if '../sdk/' not in value:
            continue
        before = text[:token.start()]
        line = before.count('\n') + 1
        where = f'{test}:{line}'
        check(value.startswith('../sdk/') and '$' not in value, f'{where}: unresolved SDK path: {value}')
        path = value[3:]
        directory = re.search(r'\bDirectory\s*\(\s*$', before)
        binding = re.search(r'\b(\w+)\s*=\s*(?:Directory\s*\(\s*)?$', before)
        if binding:
            key = binding[1] + ('.path' if directory else '')
            check(key not in aliases, f'{where}: ambiguous SDK variable {key}')
            aliases[key] = value.rstrip('/')
        if directory or (binding and path.rstrip('/') in directories):
            kind = 'directory'
            path = path.rstrip('/')
            check(path in directories, f'{where}: missing SDK directory {path}')
        else:
            kind = 'file'
            check(path in files, f'{where}: missing SDK file {path}')
        refs.append(dict(test=test, line=line, kind=kind, path=path))
    return refs


def _scan(repo, entries):
    commit, tree = _checkout(repo, 'HEAD', 'HEAD:app/test')
    check((commit, tree) == SUBJECTS[repo.name], f'{repo.name}: unexpected app commit/test tree')
    tests = _index(repo, 'app/test', '.dart')
    directories = _directories(entries)
    refs = []
    for test, data in _read_files(repo, tests):
        refs.extend(_references(test, data.decode(), entries, directories))
    return dict(app_commit=commit, test_tree=tree, dart_files=len(tests), references=refs)


def _inspect(root):
    repo = root / 'sdk-source'
    ids = _checkout(repo, 'HEAD', 'HEAD^{tree}', f'HEAD:{SDK}')
    for name, actual in zip(('commit', 'tree', 'plugin_kit_tree'), ids, strict=True):
        check(actual == IDENTITY[name], f'SDK {name} mismatch: {actual} != {IDENTITY[name]}')
    index = _index(repo, SDK)
    content = dict(_read_files(repo, index, complete=True))
    files = [dict(path=name, mode=index[name][0], git_blob_sha=index[name][1], bytes=len(data),
                  sha256=hashlib.sha256(data).hexdigest()) for name, data in content.items()]
    scan = {side: _scan(root / side, index) for side in SUBJECTS}
    manifest = dict(**IDENTITY, files=files, scan=scan)
    validate_manifest(manifest)
    return manifest, index, content


def _check_copies(root, index, content):
    for side in SUBJECTS:
        for name, data in _read_files(root / side, index, complete=True):
            check(data == content[name], f'{side}: SDK bytes differ from sdk-source: {name}')


def prepare(root: Path) -> dict:
    """Validate both worktrees before copying. Never overwrite an existing SDK."""
    root = root.resolve(strict=True)
    manifest, index, content = _inspect(root)
    destinations = [root / side / SDK for side in SUBJECTS]
    for dest in destinations:
        check(not dest.parent.is_symlink() and (not dest.parent.exists() or dest.parent.is_dir()),
              f'unsafe SDK parent: {dest.parent}')
        check(not dest.is_symlink() and not dest.exists(), f'SDK destination already exists: {dest}')
    for dest in destinations:
        shutil.copytree(root / 'sdk-source' / SDK, dest, symlinks=True)
    _check_copies(root, index, content)
    return manifest


def verify(root: Path, manifest: dict) -> None:
    """Re-read the pinned source, both test inventories and both complete SDKs."""
    validate_manifest(manifest)
    root = root.resolve(strict=True)
    current, index, content = _inspect(root)
    check(current == manifest, 'SDK manifest no longer matches the checkouts')
    _check_copies(root, index, content)
