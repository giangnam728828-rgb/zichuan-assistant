#!/usr/bin/env python3
"""Offline resource checks and Dart VM oracle. No Flutter build, pub, or repository writes."""
from pathlib import Path
import argparse, hashlib, json, os, re, shutil, subprocess, tempfile, xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parent
REPO = ROOT.parents[1] / 'repo'
APP = REPO / 'app'
MAIN = APP / 'android/app/src/main'
PET = MAIN / 'kotlin/io/github/ccch1mneyyy/dsh_app/pet'
DART = APP / 'lib/pets'
L10N = APP / 'lib/l10n'
MASCOT = 'zichuan-mascot'
ASSET = APP / f'assets/pets/{MASCOT}/pack.json'


def source(p):
    return p.read_text(encoding='utf-8')


def single(pattern, s):
    matches = re.findall(pattern, s, re.M)
    if len(matches) != 1:
        raise ValueError(f'Expected one match: {pattern}; saw {len(matches)}')
    return matches[0]


def distinct(pairs):
    obj = dict(pairs)
    if len(pairs) != len(obj):
        raise ValueError('Duplicate JSON key')
    return obj


def verify():
    if not __debug__:
        raise RuntimeError('Checks require python without -O')
    print('Resource/source checks; not AAPT or an Android build.')
    pack = json.loads(source(ASSET), object_pairs_hook=distinct)
    assert pack['id'] == ASSET.parent.name == MASCOT and pack['name'] == '知川桌宠'
    assert all(pack[k] is None for k in ('author', 'license', 'source'))
    prefs = source(DART / 'pet_prefs.dart')
    assert single(r"^const defaultPetId = '([^']+)';", prefs) == MASCOT
    assert single(r"^const builtInPets = <String>\['([^']+)'\];", prefs) == MASCOT
    assert single(r"^const noPetId = '([^']+)';", source(DART / 'pet_state.dart')) == 'none'
    library = source(DART / 'pet_library.dart')
    assert single(r"^const userPetPrefix = '([^']+)';", library) == 'user-'
    assert 'final id = userPetIdFor(pack.id);' in library and "final kept = {...json, 'id': id," in library
    assert 'if (pack.id != id) throw' in library
    print('Assets/Flutter: shipped', MASCOT, pack['name'], '; local import rewrites id to user-...; none is not a visible pack.')
    labels = {}
    keysets = []
    for lang, folder, mascot, fallback, generic in [
        ('en', 'values', 'Zichuan Mascot', 'Imported pet', 'Pet'),
        ('zh', 'values-zh', '知川桌宠', '导入的宠物', '宠物'),
    ]:
        xml = MAIN / 'res' / folder / 'i18n_strings.xml'
        data = ET.parse(xml).getroot()
        assert data.tag == 'resources'
        names = [el.get('name') for el in data.findall('string')]
        assert len(names) == len(set(names))
        keysets.append({k for k in names if k.startswith('pet_')})
        arb = json.loads(source(L10N / f'parts/bots_{lang}.arb'), object_pairs_hook=distinct)
        generated = source(L10N / f'gen/app_localizations_{lang}.dart')
        labels[lang] = {}
        for key, dartkey, expected in [('pet_mascot','botsPetMascot',mascot), ('pet_imported','botsPetImported',fallback), ('pet_label',None,generic)]:
            el, = data.findall(f"string[@name='{key}']")
            assert len(el) == 0 and el.text == expected
            labels[lang][key] = el.text
            if dartkey:
                assert el.text == arb[dartkey] == single(r"^\s*String get "+dartkey+r" => '([^']+)';", generated)
                print(f'{lang}: {key} == {dartkey} (ARB, generated Dart, Android XML): {el.text}')
        print(f'{lang}: {len(names)} nonduplicate strings, {len(keysets[-1])} pet_* strings; generic null-pack fallback: {generic}')
    assert keysets[0] == keysets[1]
    overlay = source(PET / 'PetOverlay.kt')
    assert single(r'^    val mascotId = "([^"]+)"', overlay) == MASCOT
    for key in labels['en']:
        assert overlay.count('R.string.'+key) == 1
    assert 'import io.github.ccch1mneyyy.dsh_app.i18n.AppStrings' in overlay
    assert 'import io.github.ccch1mneyyy.dsh_app.R' in overlay
    app_strings = source(PET.parent / 'i18n/AppStrings.kt')
    assert '"flutter.app_language"' in app_strings and 'val lang = language(app) ?: return app' in app_strings
    assert "static const prefsKey = 'app_language'" in source(APP / 'lib/state/locale_state.dart')
    assert 'it != "none"' in source(PET / 'OverlayPolicy.kt')
    parser = source(PET / 'PetPack.kt')
    assert 'name = (root["name"] as? String) ?: id,' in parser
    assert 'name: _string(json[\'name\']) ?? id,' in source(DART / 'pet_pack.dart')
    description = single(r'^    private fun petContentDescription\(\): String \{[\s\S]*?^    \}', overlay)
    compact = ' '.join(description.split())
    assert 'val strings = AppStrings.context(app)' in compact
    assert 'loaded?.pack ?: return strings.getString(R.string.pet_label)' in compact
    assert 'overlayPetName( pack.id, pack.name, strings.getString(R.string.pet_mascot), strings.getString(R.string.pet_imported),' in compact
    assert 'view.contentDescription = petContentDescription()' in overlay
    assert 'if (diff and ActivityInfo.CONFIG_LOCALE != 0) petView?.contentDescription = petContentDescription()' in overlay
    print('Static only: Android app-language context, null-pack label, pack.id + pack.name argument order, attach + retained locale-change paths OK.')
    print('Static Android wiring: package imports, exact ID, resource references, AppStrings/Flutter preferences, hidden none OK.')
    for p in [ASSET, PET / 'PetOverlay.kt', MAIN/'res/values/i18n_strings.xml', MAIN/'res/values-zh/i18n_strings.xml', APP/'lib/ui/pets/pet_picker.dart', L10N/'parts/bots_zh.arb', L10N/'parts/bots_en.arb']:
        print(hashlib.sha256(p.read_bytes()).hexdigest(), p.relative_to(REPO))
    return labels


# Extract the actual Dart helper, strict JSON reader and overlay field gate. The
# record supplies only the three localized getters; no Flutter runtime is mocked.
def make_dart():
    validator = source(DART / 'pet_pack_validator.dart')
    picker = source(APP / 'lib/ui/pets/pet_picker.dart')
    lines = ["import 'dart:convert'; import 'dart:io'; import 'dart:math' as math; import 'dart:typed_data';",
             source(DART / 'pet_pack_rules.g.dart'),
             validator[validator.index('class PetValidationException'):validator.index('class ValidatedPetPack')],
             source(DART / 'pet_json.dart').split('\n', 1)[1],
             validator[validator.index('String? overlayPackProblem('):],
             single(r'^const defaultPetId = [^;]+;', source(DART / 'pet_prefs.dart')),
             single(r'^const noPetId = [^;]+;', source(DART / 'pet_state.dart')),
             'typedef L10n = ({String botsPetNone, String botsPetMascot, String botsPetImported});',
             single(r'^String petDisplayName\([^\n]+\{[\s\S]*?^\}', picker)]
    lines.append(r'''
void main(List<String> args) {
  final raw = decodePetJson(File(args[0]).readAsBytesSync()) as Map<String,Object?>;
  final labels = jsonDecode(args[1]) as Map;
  final cases = <Map>[];
  const uid = 'user-$defaultPetId';
  for (final entry in labels.entries) {
    final l = (botsPetNone: 'none', botsPetMascot: entry.value['pet_mascot'] as String,
               botsPetImported: entry.value['pet_imported'] as String);
    for (final id in [defaultPetId, uid, 'user-orchid']) {
      for (final name in <String?>[null, '', '  ', '小栗', 'Zichuan Mascot', '知川桌宠', '  🐈  Cat   ',
                                   id, ' \t$id\n', defaultPetId, ' $defaultPetId ', 'x-$defaultPetId',
                                   '\uFEFF$defaultPetId\u0085', '\u0085$id', '\uFEFF', '\u0085',
                                   '\u00a0星 光\u3000', '\uFEFF小栗\u0085', 'Zichuan\uFEFFMascot']) {
        final packed = {...raw, 'id': id, 'name': name};
        if (name == null) packed.remove('name');
        final data = decodePetJson(utf8.encode(jsonEncode(packed))) as Map<String,Object?>;
        _checkJsonValue(data, 0);
        if (overlayPackProblem(data) != null) throw StateError('Overlay gate rejected input');
        final received = (data['name'] as String?) ?? id;
        cases.add({'lang':entry.key,'id':id,'name':name,'expected':petDisplayName(l,id,received),
                   'mascot':l.botsPetMascot,'imported':l.botsPetImported});
      }
    }
  }
  final trim = [for (var i = 0; i <= 0xffff; i++) if (String.fromCharCode(i).trim().isEmpty) i];
  stdout.writeln(jsonEncode({'trim':trim,'cases':cases}));
}
''')
    return '\n'.join(lines)


def oracle(bin, labels):
    with tempfile.TemporaryDirectory(prefix='dart-', dir=ROOT) as d:
        probe = Path(d)/'labels.dart'
        probe.write_text(make_dart())
        env = dict(os.environ, DART_SUPPRESS_ANALYTICS='true', HOME=d, TMPDIR=d)
        subprocess.run([bin, '--version'], cwd=d, env=env, check=True)
        run = subprocess.run([bin, '--disable-dart-dev', str(probe), str(ASSET), json.dumps(labels)],
                             env=env, cwd=d, stdout=subprocess.PIPE, check=True, text=True, timeout=60)
        result = json.loads(run.stdout)
        assert len(result['cases']) == 114
        print('Real extracted Dart JSON decoder + field gate + petDisplayName:', len(result['cases']), 'cases; not a full ZIP import.')
        print('Dart VM single-character trim set:', ','.join(f'U+{it:04X}' for it in result['trim']))
        print('Dart output sha256:', hashlib.sha256(run.stdout.encode()).hexdigest())
        return run.stdout


if __name__ == '__main__':
    p = argparse.ArgumentParser()
    p.add_argument('--dart', help='Optional path to the Dart SDK VM binary')
    args = p.parse_args()
    labels = verify()
    if args.dart:
        text = oracle(args.dart, labels)
        oracle_file = ROOT / 'oracle.json'
        if oracle_file.exists():
            assert oracle_file.read_text() == text, 'Dart oracle drifted from saved reference'
            print('Fresh Dart result matches the archived oracle byte for byte.')
        else:
            with oracle_file.open('x') as out:
                out.write(text)
    print('PASS')
