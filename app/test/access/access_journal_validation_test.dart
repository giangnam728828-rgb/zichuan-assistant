// Strict journal parsing and the journal/store seams.

import 'dart:convert';

import 'package:dsh_app/state/access_apply_journal.dart';
import 'package:dsh_app/state/access_state.dart';
import 'package:flutter_test/flutter_test.dart';

AccessApplyJournal _journal({
  String id = 'op-1',
  List<String> features = const ['files'],
  Map<AccessApplyOpKind, AccessApplyOp>? ops,
}) => AccessApplyJournal(
  operationId: id,
  createdAt: 1,
  updatedAt: 2,
  features: features,
  skipped: const [],
  ops:
      ops ??
      {if (features.contains('files')) AccessApplyOpKind.files: const AccessApplyOp(kind: AccessApplyOpKind.files)},
);

void main() {
  group('journal validation', () {
    test('accepts a complete journal and a valid empty selection', () {
      final text = jsonEncode(_journal().toJson());
      expect(AccessApplyJournal.read(text).status, JournalRecordStatus.valid);

      final empty = AccessApplyJournal(
        operationId: 'empty',
        createdAt: 1,
        updatedAt: 1,
        features: const ['voice'],
        skipped: const [],
        ops: const {},
      );
      final record = AccessApplyJournal.read(jsonEncode(empty.toJson()));
      expect(record.status, JournalRecordStatus.valid);
      expect(record.journal!.unfinished, isFalse);
    });

    test('a damaged or incomplete record is corrupt, not an empty batch', () {
      final good = _journal().toJson();

      Map<String, Object?> fresh() => jsonDecode(jsonEncode(good)) as Map<String, Object?>;

      final missingOps = fresh()..remove('ops');
      final emptyOps = fresh()..['ops'] = <String, Object?>{};
      final listOps = fresh()..['ops'] = <Object?>[];
      final unknownKind = fresh()
        ..['ops'] = <String, Object?>{
          'unknown': {'kind': 'unknown', 'state': 'pending', 'attempts': 0, 'updatedAt': 1},
        };
      final keyMismatch = fresh()
        ..['ops'] = <String, Object?>{
          'files': {'kind': 'phoneEnable', 'state': 'pending', 'attempts': 0, 'updatedAt': 1},
        };
      final wrongState = fresh()
        ..['ops'] = <String, Object?>{
          'files': {'kind': 'files', 'state': 'nonsense', 'attempts': 0, 'updatedAt': 1},
        };
      final wrongAttempts = fresh()
        ..['ops'] = <String, Object?>{
          'files': {'kind': 'files', 'state': 'pending', 'attempts': 'two', 'updatedAt': 1},
        };
      final badFeature = fresh()..['selectedFeatures'] = <Object?>['nope'];
      final stringFeatures = fresh()..['selectedFeatures'] = 'files';
      final duplicateFeature = fresh()..['selectedFeatures'] = <Object?>['files', 'files'];
      final badSkipped = fresh()..['skippedItems'] = <Object?>['nope'];
      final missingPhone = fresh()..['selectedFeatures'] = <Object?>['files', 'phone'];
      final extraOp = jsonDecode(jsonEncode(_journal(features: const ['voice']).toJson())) as Map<String, Object?>;
      extraOp['ops'] = <String, Object?>{
        'files': {'kind': 'files', 'state': 'pending', 'attempts': 0, 'updatedAt': 1},
      };
      final wrongVersion = fresh()..['schemaVersion'] = 99;
      final noOp = fresh()..['operationId'] = '';

      for (final value in [
        missingOps,
        emptyOps,
        listOps,
        unknownKind,
        keyMismatch,
        wrongState,
        wrongAttempts,
        badFeature,
        stringFeatures,
        duplicateFeature,
        badSkipped,
        missingPhone,
        extraOp,
        wrongVersion,
        noOp,
      ]) {
        expect(
          AccessApplyJournal.read(jsonEncode(value)).status,
          JournalRecordStatus.corrupt,
          reason: jsonEncode(value),
        );
      }
      expect(AccessApplyJournal.read('{not valid json').status, JournalRecordStatus.corrupt);
      expect(AccessApplyJournal.read(null).status, JournalRecordStatus.missing);
    });

    test('names used by validation match the state enums', () {
      expect(AccessApplyJournal.featureNames, {for (final f in AccessFeature.values) f.name});
      expect(AccessApplyJournal.itemNames, {for (final i in AccessItem.values) i.name});
    });
  });
}
