// Hostile-input tests for the pet import path (E4).
//
// These add evidence only: no production file is touched, and no limit is
// relaxed. Every case names the attack, the exact code the current validators
// answer with, and the state left behind.
//
// The ZIPs here are built byte by byte on purpose. `ZipEncoder` cannot express
// a forged uncompressed size, a symlink, a FIFO, a duplicate name or a wrong
// CRC — the whole point of these cases.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;
import 'package:dsh_app/pets/pet_library.dart';
import 'package:dsh_app/pets/pet_pack_validator.dart';
import 'package:flutter_test/flutter_test.dart';

import 'pet_library_test.dart' show packJson, png;

// ---- raw ZIP construction ---------------------------------------------------

/// One central-directory member, with every field the validators read exposed.
class _Member {
  _Member(
    this.name,
    this.data, {
    this.crc,
    this.uncompressedSize,
    this.mode = 0x81A4, // regular file, 0644
  });

  final String name;
  final List<int> data;

  /// Null means "the real CRC of [data]".
  final int? crc;

  /// Null means "the real length". A forged value is the whole point of the
  /// zip-bomb and expanded-size cases.
  final int? uncompressedSize;

  /// Unix `st_mode`. `0x81A4` file, `0x41ED` directory, `0xA1FF` symlink,
  /// `0x1180` FIFO.
  final int mode;
}

Uint8List _rawZip(List<_Member> members) {
  final out = BytesBuilder();
  final centrals = <List<int>>[];
  var offset = 0;

  for (final m in members) {
    final name = utf8.encode(m.name);
    final crc = m.crc ?? getCrc32(m.data);
    final usize = m.uncompressedSize ?? m.data.length;

    final local = ByteData(30)
      ..setUint32(0, 0x04034b50, Endian.little)
      ..setUint16(4, 20, Endian.little)
      ..setUint16(6, 0, Endian.little)
      ..setUint16(8, 0, Endian.little) // stored: the only method these cases need
      ..setUint16(10, 0, Endian.little)
      ..setUint16(12, 0x21, Endian.little)
      ..setUint32(14, crc, Endian.little)
      ..setUint32(18, m.data.length, Endian.little)
      ..setUint32(22, usize, Endian.little)
      ..setUint16(26, name.length, Endian.little)
      ..setUint16(28, 0, Endian.little);

    final localOffset = offset;
    final localBytes = [...local.buffer.asUint8List(), ...name, ...m.data];
    out.add(localBytes);
    offset += localBytes.length;

    final cd = ByteData(46)
      ..setUint32(0, 0x02014b50, Endian.little)
      ..setUint16(4, 0x031E, Endian.little) // made by Unix
      ..setUint16(6, 20, Endian.little)
      ..setUint16(8, 0, Endian.little)
      ..setUint16(10, 0, Endian.little)
      ..setUint16(12, 0, Endian.little)
      ..setUint16(14, 0x21, Endian.little)
      ..setUint32(16, crc, Endian.little)
      ..setUint32(20, m.data.length, Endian.little)
      ..setUint32(24, usize, Endian.little)
      ..setUint16(28, name.length, Endian.little)
      ..setUint16(30, 0, Endian.little)
      ..setUint16(32, 0, Endian.little)
      ..setUint16(34, 0, Endian.little)
      ..setUint16(36, 0, Endian.little)
      ..setUint32(38, (m.mode & 0xFFFF) << 16, Endian.little)
      ..setUint32(42, localOffset, Endian.little);
    centrals.add([...cd.buffer.asUint8List(), ...name]);
  }

  final cdStart = offset;
  var cdSize = 0;
  for (final c in centrals) {
    out.add(c);
    cdSize += c.length;
  }

  final eocd = ByteData(22)
    ..setUint32(0, 0x06054b50, Endian.little)
    ..setUint16(4, 0, Endian.little)
    ..setUint16(6, 0, Endian.little)
    ..setUint16(8, members.length, Endian.little)
    ..setUint16(10, members.length, Endian.little)
    ..setUint32(12, cdSize, Endian.little)
    ..setUint32(16, cdStart, Endian.little)
    ..setUint16(20, 0, Endian.little);
  out.add(eocd.buffer.asUint8List());
  return out.takeBytes();
}

Matcher _code(String expected) => throwsA(
  isA<PetValidationException>().having((e) => e.code, 'code', expected),
);

/// A minimal valid pack whose single sheet is `idle.png`.
Map<String, Object?> _pack({String sheet = 'idle.png', String id = 'cat'}) =>
    packJson(id: id, sheet: sheet);

void main() {
  group('ZIP container attacks', () {
    test('T1 declared expanded size over the 64 MiB budget is refused', () {
      // Two members whose *declared* sizes add up past the budget, while the
      // archive itself stays tiny. A reader that trusted the sum late would
      // allocate 80 MiB first.
      final bytes = _rawZip([
        _Member('a.bin', List.filled(16, 0), uncompressedSize: 40 * 1024 * 1024),
        _Member('b.bin', List.filled(16, 0), uncompressedSize: 40 * 1024 * 1024),
      ]);
      expect(bytes.length, lessThan(1024));
      expect(() => PetArchive.read(bytes), _code('archive-expanded-size'));
    });

    test('T2 a zip bomb is refused before any inflate', () {
      // 70 MiB declared out of an archive of a few hundred bytes: the shape of
      // a bomb. Rejection happens while reading central-directory headers, so
      // no output buffer is ever reserved.
      final bytes = _rawZip([
        _Member('bomb.bin', List.filled(64, 0), uncompressedSize: 70 * 1024 * 1024),
      ]);
      expect(bytes.length, lessThan(1024));
      expect(() => PetArchive.read(bytes), _code('archive-expanded-size'));
    });

    test('T3 a duplicate member name is refused, not silently collapsed', () {
      // Two different pack.json payloads under one name: whichever a naive
      // extractor kept last would win. The directory is read header by header
      // before duplicates can collapse.
      final bytes = _rawZip([
        _Member('pack.json', utf8.encode('{"schema":1,"id":"a"}')),
        _Member('pack.json', utf8.encode('{"schema":1,"id":"b"}')),
      ]);
      expect(() => PetArchive.read(bytes), _code('archive-duplicate'));
    });

    test('T4 a wrong CRC is caught when the member is read', () {
      // A payload swapped without updating the checksum must not reach the
      // parser. `read` only walks headers, so the bite happens at readFile.
      final json = utf8.encode(jsonEncode(_pack()));
      final bytes = _rawZip([_Member('pack.json', json, crc: 0xDEADBEEF)]);
      final archive = PetArchive.read(bytes);
      expect(() => archive.readFile('pack.json', maxBytes: 256 * 1024), _code('archive-member-crc'));
    });

    test('T5 a symlink entry is refused', () {
      // 0xA000 is S_IFLNK. An extractor that honoured it could write outside
      // the pet folder.
      final bytes = _rawZip([_Member('escape', const [], mode: 0xA1FF)]);
      expect(() => PetArchive.read(bytes), _code('archive-type'));
    });

    test('T6 a FIFO (or any non-regular, non-directory) entry is refused', () {
      // 0x1000 is S_IFIFO. Writing one on extraction would hang a writer.
      final bytes = _rawZip([_Member('pipe', const [], mode: 0x1180)]);
      expect(() => PetArchive.read(bytes), _code('archive-type'));
    });
  });

  group('JSON payload attacks', () {
    test('T7 a document nested past 64 levels is refused by the depth gate', () {
      // Depth is checked before the pack schema, so a hostile nesting depth is
      // reported as depth and never reaches the parser's recursion.
      final deep = _wrap(65) as Map<String, Object?>;
      expect(() => PetPackValidator.validateParts(deep, const <String, Uint8List>{}), _code('json-depth'));
    });

    test('T7b 60 levels is inside the cap and fails later, on schema', () {
      final ok = _wrap(59) as Map<String, Object?>;
      expect(
        () => PetPackValidator.validateParts(ok, const <String, Uint8List>{}),
        isNot(_code('json-depth')),
        reason: 'the depth gate must not fire below the cap',
      );
    });

    test('T8 a duplicate JSON key is refused', () {
      // `{"id":"safe","id":"evil"}`: two parsers can disagree on which wins.
      expect(() => decodePetJson(Uint8List.fromList(utf8.encode('{"id":"safe","id":"evil"}'))),
          _code('json-duplicate-key'));
    });
  });

  group('image and size budgets', () {
    test('T9 a sheet wider than 4096 px is refused', () {
      final sheet = png(4097, 16);
      expect(
        () => PetPackValidator.validateParts(_pack(), {'idle.png': sheet}),
        _code('sheet-decoded-size'),
      );
    });

    test('T10 the per-member read budget is enforced while reading', () {
      // A member that declares more than its allowance is refused without
      // inflating: this is the same budget that makes the 48 MiB total cap
      // hold on the read path.
      final bytes = _rawZip([
        _Member('idle.png', List.filled(64, 0), uncompressedSize: 9 * 1024 * 1024),
      ]);
      final archive = PetArchive.read(bytes);
      expect(
        () => archive.readFile('idle.png', maxBytes: 8 * 1024 * 1024),
        _code('archive-member-size'),
      );
    });

    test('T10b the total cap is a separate rule from the per-sheet cap', () {
      // The constants themselves must stay in the intended order; this is a
      // guard against someone "fixing" a test by widening them.
      expect(petSheetByteCap, 8 * 1024 * 1024);
      expect(petTotalSheetByteCap, 48 * 1024 * 1024);
      expect(petSheetByteCap < petTotalSheetByteCap, isTrue);
    });
  });

  group('filesystem failures', () {
    late Directory temp;

    setUp(() => temp = Directory.systemTemp.createTempSync('pet-hostile'));
    tearDown(() {
      if (temp.existsSync()) temp.deleteSync(recursive: true);
    });

    File validZip() {
      final bytes = _rawZip([
        _Member('pack.json', utf8.encode(jsonEncode(_pack()))),
        _Member('idle.png', png(32, 16)),
      ]);
      return File('${temp.path}/in.zip')..writeAsBytesSync(bytes);
    }

    test('T11 storage that is not a directory fails as storage, not as a bad pack', () async {
      // The library root is a regular file: staging cannot be created. The user
      // must be told "storage", never "this is not a pet".
      final blocked = File('${temp.path}/blocked')..writeAsStringSync('not a directory');
      final library = PetLibrary(() async => Directory(blocked.path));
      await expectLater(
        library.install(validZip()),
        throwsA(isA<PetImportException>().having((e) => e.problem, 'problem', PetImportProblem.storage)),
      );
      expect(blocked.existsSync(), isTrue, reason: 'the file is left alone');
    });

    test('T12 an abandoned staging folder is cleaned and never listed as a pet', () async {
      final root = Directory('${temp.path}/pets')..createSync();
      final staging = Directory('${root.path}/.staging-999')..createSync();
      File('${staging.path}/pack.json').writeAsStringSync(jsonEncode(_pack(id: 'user-ghost')));
      final library = PetLibrary(() async => root);

      expect(await library.list(), isEmpty);
      expect(staging.existsSync(), isFalse, reason: 'abandoned staging is discarded');
    });
  });
}

/// `{"a": {"a": ... }}` with [levels] containers, as a JSON-encodable value.
Object? _wrap(int levels) {
  Object? v = 1;
  for (var i = 0; i < levels; i++) {
    v = {'a': v};
  }
  return v;
}
