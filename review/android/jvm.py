#!/usr/bin/env python3
"""Compile real pure Kotlin + complete JVM test classes, outside the checkout."""
from contract import ROOT, REPO, APP, ASSET, PET, source, single
import argparse, hashlib, json, os, shlex, subprocess, tempfile

TEST = APP / 'android/app/src/test/kotlin/io/github/ccch1mneyyy/dsh_app/pet'
MAIN = [PET.parent / 'phone/Json.kt', PET / 'PetPack.kt', PET / 'PetVisual.kt', PET / 'OverlayPolicy.kt']
TESTS = [TEST / (name+'Test.kt') for name in ['BuiltInMascot','PetPack','PetPush','OverlayMachine','PetVisualFixtures']]


def sha(p):
    with p.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def run(cmd, d):
    print('+', shlex.join([str(arg) for arg in cmd]), flush=True)
    status = subprocess.run(cmd, cwd=REPO, env=dict(os.environ, HOME=str(d), TMPDIR=str(d)), timeout=240)
    print('[exit code:', str(status.returncode)+']', flush=True)
    status.check_returncode()


def verify(mode, d):
    lock = json.loads(source(ROOT/'jars.lock.json'))
    jars = [ROOT/'tool-jars'/name for name in lock]
    for file in jars:
        if file.is_symlink() or file.resolve().parent != ROOT/'tool-jars' or sha(file) != lock[file.name]['sha256']:
            raise ValueError('Jar verification failed: '+str(file))
    tools = os.pathsep.join(str(f) for f in jars)
    runtime = os.pathsep.join(str(f) for f in jars if f.name.startswith(('kotlin-stdlib-', 'junit-', 'hamcrest-core-', 'annotations-')))
    raw = PET/'PetOverlay.kt' if mode == 'after' else ROOT/'PetOverlay.before.kt'
    tests = TESTS.copy()
    if mode == 'before':
        tests[0] = ROOT/'BuiltInMascotTest.before.kt'
    code = source(raw)
    package = single(r'^package .+$', code)
    function = single(r'^internal fun overlayPetName\([\s\S]+?^\}', code)
    selected = d/'OverlayName.kt'
    selected.write_text(package+'\n\n'+function+'\n')
    sprites = source(PET/'PetSprites.kt')
    budget = single(r'^        const val SHEET_BYTES = .+$', sprites)
    scale = single(r'^        fun perLogicalFor\([\s\S]+?^        \}', sprites)
    spr = d/'PetSprites.kt'
    spr.write_text(package+'\n\nimport kotlin.math.ceil\n\ninternal object PetSprites {\n'+budget+'\n'+scale+'\n}\n')
    print('MODE', mode, '; SHA-256 verified', len(jars), 'jars')
    print('Extracted exactly (only package/import/container added):\n'+source(selected)+source(spr))
    print('Unmodified tests + full pure sources, no Android build, device or instrumentation.')
    oracle = ROOT / 'oracle.json'
    inputs = [*MAIN, *tests, selected, spr, ROOT/'Matrix.kt']
    for p in [raw, PET/'PetSprites.kt', *inputs, ASSET, oracle]:
        print(sha(p), p.relative_to(REPO) if p.is_relative_to(REPO) else p.name)
    base = ['java', '-XX:ActiveProcessorCount=2', '-XX:-UsePerfData', '-Xmx480m', '-Djava.io.tmpdir='+str(d), '-Duser.home='+str(d), '-Dfile.encoding=UTF-8']
    out = d/'classes'
    run([*base, '-cp', tools, 'org.jetbrains.kotlin.cli.jvm.K2JVMCompiler', '-version', '-no-stdlib', '-no-reflect', '-jvm-target', '17', '-classpath', runtime, '-d', out, *inputs], d)
    run([*base, '-cp', str(out)+os.pathsep+runtime, 'io.github.ccch1mneyyy.dsh_app.pet.MatrixKt', mode, oracle, ASSET], d)


if __name__ == '__main__':
    p = argparse.ArgumentParser()
    p.add_argument('mode', choices=['before','red','after'], help='before: original tests + helper; red: new tests on original helper; after: checkout sources')
    args = p.parse_args()
    with tempfile.TemporaryDirectory(prefix='jvm-', dir=ROOT) as d:
        verify(args.mode, type(ROOT)(d))
