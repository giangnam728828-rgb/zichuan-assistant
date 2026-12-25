// ZA-P0-PR3-REVIEW-FIX-001: delta output size cap, shared target path lock for
// downloadPatched, Release draft type validation, and authorized 768/512 MiB
// per-kind download limits. Header tests never create hundreds of MiB files.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dsh_app/update/delta.dart';
import 'package:dsh_app/update/downloader.dart';
import 'package:dsh_app/update/release.dart';
import 'package:dsh_app/update/update_config.dart';
import 'package:dsh_app/update/update_http.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

List<int> _hexBytes(String hex) => [
  for (var i = 0; i < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16),
];

/// A tiny DSHDLT01 patch whose header claims [targetLengthBits] (raw u64 bit
/// pattern) and whose op stream writes [emitByte] (when non-null) then ENDs.
/// With a multi-byte target length it fails inside the build loop at END (never
/// producing that many bytes), proving whether the header gate let it enter
/// the normal build path.
List<int> tinyHeaderPatch(List<int> base, String targetShaHex, int targetLengthBits, {int? emitByte}) => [
  ...ascii.encode('DSHDLT01'),
  ...sha256.convert(base).bytes,
  ..._hexBytes(targetShaHex),
  ...(ByteData(8)..setUint64(0, targetLengthBits)).buffer.asUint8List(),
  if (emitByte != null) ...deltaData([emitByte]),
  ...deltaEnd,
];

String _sha(List<int> b) => sha256.convert(b).toString();

void main() {
  late Directory dir;
  late Directory baseDir;
  late File baseFile;
  final baseBytes = utf8.encode('installed base apk bytes');
  final targetBytes = utf8.encode('patched target apk bytes');

  setUp(() {
    dir = Directory.systemTemp.createTempSync('dsh_pr3_reviewfix_dl_');
    baseDir = Directory('${dir.path}/_base')..createSync();
    baseFile = File('${baseDir.path}/base.apk')..writeAsBytesSync(baseBytes);
  });
  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  DownloadUrl u(String host, String path) => DownloadUrl(Uri.parse('https://$host/$path'), mirrorId: host, label: host);

  ReleasePatch patchMeta(List<int> patchBytes, {String name = 'p.bin', int? size}) =>
      ReleasePatch(from: _sha(baseBytes), name: name, size: size ?? patchBytes.length, sha256: _sha(patchBytes));

  void expectNoLeftovers() {
    final left = dir.listSync().map((e) => e.path).where((p) => p != baseDir.path).toList();
    expect(left, isEmpty, reason: 'output dir must contain no incomplete APK/.part/patch temp: $left');
  }

  group('P1-1: delta output APK absolute size limit from header', () {
    test('expectedSize == null and header target length > 768 MiB is refused before writing output', () async {
      for (final over in [maxApkDownloadBytes + 1, maxApkDownloadBytes + 50 * 1024 * 1024]) {
        final pBytes = tinyHeaderPatch(baseBytes, _sha(targetBytes), over);
        final res = await ApkDownloader(http: FakeHttp({'https://one/p.bin': fileRoute(pBytes)}), directory: dir)
            .downloadPatched(
              patch: patchMeta(pBytes),
              base: baseFile,
              fileName: 'a.apk',
              sha256: _sha(targetBytes),
              expectedSize: null, // metadata omitted: must still read header cap
              urls: [u('one', 'p.bin')],
            );
        expect(res, isA<DownloadFailed>());
        expectNoLeftovers();
      }
      // Direct applyDeltaPatch with expectedSize/targetSize omitted: FormatException before out created.
      final out = File('${dir.path}/direct.apk');
      final pFile = File('${dir.path}/hdr.bin')
        ..writeAsBytesSync(tinyHeaderPatch(baseBytes, _sha(targetBytes), maxApkDownloadBytes + 1, emitByte: 1));
      await expectLater(
        applyDeltaPatch(
          base: baseFile,
          patch: pFile,
          out: out,
          baseSha256: _sha(baseBytes),
          targetSha256: _sha(targetBytes),
          maxTargetBytes: maxApkDownloadBytes,
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            'the patch target length exceeds the allowed limit',
          ),
        ),
      );
      expect(out.existsSync(), isFalse, reason: 'rejected before creating/writing output file');
      await pFile.delete();
      expectNoLeftovers();
    });

    test('expectedSize within cap but header target length > 768 MiB is refused and cleans stale part', () async {
      File('${dir.path}/a.apk.part').writeAsBytesSync(List.filled(32, 9));
      final pBytes = tinyHeaderPatch(baseBytes, _sha(targetBytes), maxApkDownloadBytes + 7, emitByte: 1);
      final res = await ApkDownloader(http: FakeHttp({'https://one/p.bin': fileRoute(pBytes)}), directory: dir)
          .downloadPatched(
            patch: patchMeta(pBytes),
            base: baseFile,
            fileName: 'a.apk',
            sha256: _sha(targetBytes),
            expectedSize: targetBytes.length, // well inside the limit
            urls: [u('one', 'p.bin')],
          );
      expect(res, isA<DownloadFailed>());
      expectNoLeftovers();
    });

    test('header length exactly 768 MiB is allowed into normal build path (not rejected by size gate)', () async {
      final out = File('${dir.path}/exact.apk');
      // Header target length == maxApkDownloadBytes with a 1-byte DATA op then END:
      // passing the cap gate lets _run emit 1 byte and reach END's length/hash check.
      final exactPBytes = tinyHeaderPatch(baseBytes, _sha(targetBytes), maxApkDownloadBytes, emitByte: 7);
      final pFile = File('${baseDir.path}/exact_hdr.bin')..writeAsBytesSync(exactPBytes);
      await expectLater(
        applyDeltaPatch(
          base: baseFile,
          patch: pFile,
          out: out,
          baseSha256: _sha(baseBytes),
          targetSha256: _sha(targetBytes),
          maxTargetBytes: maxApkDownloadBytes, // targetSize omitted: header must pass
        ),
        throwsA(isA<FormatException>().having((e) => e.message, 'message', 'the patch did not build the target')),
      );
      expect(out.existsSync(), isFalse, reason: 'incomplete build deleted by DeltaPatch finally');
      await pFile.delete();

      // Also via downloadPatched: patch is fetched and build entered (not pre-download refusal).
      final http = FakeHttp({'https://one/p.bin': fileRoute(exactPBytes)});
      final res = await ApkDownloader(http: http, directory: dir).downloadPatched(
        patch: patchMeta(exactPBytes),
        base: baseFile,
        fileName: 'a.apk',
        sha256: _sha(targetBytes),
        expectedSize: maxApkDownloadBytes, // exactly at cap passes declared pre-check too
        urls: [u('one', 'p.bin')],
      );
      expect(res, isA<DownloadFailed>());
      expect((res as DownloadFailed).failure, DownloadFailure.checksum, reason: 'reached build stage');
      expect(http.requests, isNotEmpty);
      expectNoLeftovers();
    });

    test('illegal / out-of-range u64 target lengths and negative expectedSize fail closed', () async {
      final cases = <(int bits, int? expectedSize)>[
        (-1, null), // 0xFFFFFFFFFFFFFFFF: u64 max wraps negative in Dart int
        (-9223372036854775808, null), // 0x8000000000000000 (bit 63 set)
        (1 << 62, null), // 2^62, huge positive > cap
        (64, 63), // declared expectedSize mismatch with header length
        (64, -1), // negative declared expectedSize rejected before HTTP
      ];
      for (final (bits, declared) in cases) {
        final pBytes = tinyHeaderPatch(baseBytes, _sha(targetBytes), bits, emitByte: 1);
        final http = FakeHttp({'https://one/p.bin': fileRoute(pBytes)});
        final res = await ApkDownloader(http: http, directory: dir).downloadPatched(
          patch: patchMeta(pBytes),
          base: baseFile,
          fileName: 'a.apk',
          sha256: _sha(targetBytes),
          expectedSize: declared,
          urls: [u('one', 'p.bin')],
        );
        expect(res, isA<DownloadFailed>(), reason: 'bits=$bits declared=$declared');
        if (declared != null && declared < 0) {
          expect(http.requests, isEmpty, reason: 'negative expectedSize refused before HTTP');
        }
        expectNoLeftovers();
      }
    });

    test('mismatched expectedSize (both inside cap) is rejected and cleans all temp artifacts', () async {
      // Patch that would build targetBytes (small), but metadata claims another size.
      final pBytes = deltaPatch(baseBytes, targetBytes, [deltaData(targetBytes), deltaEnd]);
      final res = await ApkDownloader(http: FakeHttp({'https://one/p.bin': fileRoute(pBytes)}), directory: dir)
          .downloadPatched(
            patch: patchMeta(pBytes),
            base: baseFile,
            fileName: 'a.apk',
            sha256: _sha(targetBytes),
            expectedSize: targetBytes.length + 1, // mismatch inside cap
            urls: [u('one', 'p.bin')],
          );
      expect(res, isA<DownloadFailed>());
      expectNoLeftovers();
    });
  });

  group('User-authorized 768 MiB APK / 512 MiB Patch separate ceilings', () {
    test('constants and arithmetic boundaries without large allocations', () {
      expect(maxApkDownloadBytes, 805306368);
      expect(maxPatchDownloadBytes, 536870912);
      // Exact fit passes chunkFitsDownloadLimit; one byte past fails; overflow-safe.
      expect(chunkFitsDownloadLimit(maxApkDownloadBytes - 1, 1, maxApkDownloadBytes), isTrue);
      expect(chunkFitsDownloadLimit(maxApkDownloadBytes, 1, maxApkDownloadBytes), isFalse);
      expect(chunkFitsDownloadLimit(maxPatchDownloadBytes - 1, 1, maxPatchDownloadBytes), isTrue);
      expect(chunkFitsDownloadLimit(maxPatchDownloadBytes, 1, maxPatchDownloadBytes), isFalse);
      expect(chunkFitsDownloadLimit(1 << 62, 1 << 62, maxApkDownloadBytes), isFalse);
    });

    test(
      'APK exactly 768 MiB declared size passes pre-download gate; +1 rejected before HTTP and cleans part',
      () async {
        final http = FakeHttp({
          'https://one/a.apk': (_, _) => UpdateHttpResponse(status: 404, body: const Stream<List<int>>.empty()),
        });
        final d = ApkDownloader(http: http, directory: dir, retriesPerUrl: 0);
        await d.download(
          fileName: 'a.apk',
          sha256: _sha(targetBytes),
          expectedSize: maxApkDownloadBytes, // exact 768 MiB -> allowed to request
          urls: [u('one', 'a.apk')],
        );
        expect(http.requests, hasLength(1), reason: 'exact 768 MiB declared APK not refused by size gate');

        File('${dir.path}/a.apk.part').writeAsBytesSync([1, 2, 3]);
        final res = await d.download(
          fileName: 'a.apk',
          sha256: _sha(targetBytes),
          expectedSize: maxApkDownloadBytes + 1,
          urls: [u('one', 'a.apk')],
        );
        expect(res, isA<DownloadFailed>());
        expect(http.requests, hasLength(1), reason: '768 MiB + 1 still refused before HTTP');
        expect(File('${dir.path}/a.apk.part').existsSync(), isFalse);
        expect(File('${dir.path}/a.apk').existsSync(), isFalse);
      },
    );

    test('APK stream at exact small configured cap succeeds; one byte over aborts and cleans .part', () async {
      final body64 = List<int>.generate(64, (i) => i & 255);
      final ok = await ApkDownloader(
        http: FakeHttp({'https://one/a.apk': fileRoute(body64)}),
        directory: dir,
        maxBytes: 64,
        retriesPerUrl: 0,
      ).download(fileName: 'a.apk', sha256: _sha(body64), urls: [u('one', 'a.apk')]);
      expect(ok, isA<DownloadDone>());
      expect(_sha((ok as DownloadDone).file.readAsBytesSync()), _sha(body64));
      await ok.file.delete();

      final over = await ApkDownloader(
        http: FakeHttp({
          'https://one/a.apk': (_, _) => UpdateHttpResponse(
            status: 200,
            // Content-Length omitted: proves stream counting itself enforces cap.
            body: Stream<List<int>>.fromIterable([body64.sublist(0, 32), body64.sublist(32)]),
          ),
        }),
        directory: dir,
        maxBytes: 63,
        retriesPerUrl: 0,
      ).download(fileName: 'a.apk', sha256: _sha(body64), urls: [u('one', 'a.apk')]);
      expect(over, isA<DownloadFailed>());
      expect(File('${dir.path}/a.apk.part').existsSync(), isFalse);
      expect(File('${dir.path}/a.apk').existsSync(), isFalse);
    });

    test('Patch exactly 512 MiB declared size passes pre-download gate; Patch 512 MiB+1 (<768 MiB) refused', () async {
      // Build valid target if patch body arrives; declared patch.size at exact 512 MiB -> reaches HTTP.
      final pBytes = deltaPatch(baseBytes, targetBytes, [deltaData(targetBytes), deltaEnd]);
      final http = FakeHttp({'https://one/p.bin': fileRoute(pBytes)});
      final d = ApkDownloader(http: http, directory: dir, retriesPerUrl: 0);
      await d.downloadPatched(
        patch: patchMeta(pBytes, size: maxPatchDownloadBytes), // exact 512 MiB -> allowed to request
        base: baseFile,
        fileName: 'a.apk',
        sha256: _sha(targetBytes),
        expectedSize: targetBytes.length,
        urls: [u('one', 'p.bin')],
      );
      expect(http.requests, isNotEmpty, reason: 'patch declared size == 512 MiB not blocked pre-HTTP');

      // Between 512 MiB and 768 MiB: must be ACCEPTED for APK download, but REFUSED for Patch.
      final midCap = maxPatchDownloadBytes + 1; // also 600 MiB below: test 600 MiB too
      for (final s in [midCap, 600 * 1024 * 1024]) {
        expect(s, lessThan(maxApkDownloadBytes));
        // Patch path: refused before HTTP and cleans stale public patch .part.
        File('${dir.path}/p.bin.part').writeAsBytesSync([7, 7, 7]);
        final httpP = FakeHttp({'https://one/p.bin': fileRoute(pBytes)});
        final pr = await ApkDownloader(http: httpP, directory: dir, retriesPerUrl: 0).downloadPatched(
          patch: patchMeta(pBytes, size: s),
          base: baseFile,
          fileName: 'a.apk',
          sha256: _sha(targetBytes),
          expectedSize: targetBytes.length,
          urls: [u('one', 'p.bin')],
        );
        expect(pr, isA<DownloadFailed>(), reason: 'patch declared $s must exceed 512 MiB patch cap');
        expect(httpP.requests, isEmpty, reason: 'oversize patch refused before HTTP');
        expect(File('${dir.path}/p.bin.part').existsSync(), isFalse, reason: 'refused patch part cleaned');

        // APK direct download path: same declared size is inside 768 MiB -> reaches HTTP.
        final httpA = FakeHttp({'https://one/a.apk': fileRoute(targetBytes)});
        await ApkDownloader(
          http: httpA,
          directory: dir,
          retriesPerUrl: 0,
        ).download(fileName: 'a.apk', sha256: _sha(targetBytes), expectedSize: s, urls: [u('one', 'a.apk')]);
        expect(httpA.requests, isNotEmpty, reason: 'APK declared $s < 768 MiB reaches network');
        final f = File('${dir.path}/a.apk');
        if (f.existsSync()) f.deleteSync();
      }
      expectNoLeftovers();
    });

    test('Patch download enforces its own maxPatchBytes (not APK maxBytes) on streamed bytes', () async {
      final pBytes = deltaPatch(baseBytes, targetBytes, [deltaData(targetBytes), deltaEnd]);
      // APK ceiling high (768 MiB), Patch ceiling set to pBytes.length - 1 -> patch stream refused.
      final tight = ApkDownloader(
        http: FakeHttp({'https://one/p.bin': fileRoute(pBytes)}),
        directory: dir,
        retriesPerUrl: 0,
        maxPatchBytes: pBytes.length - 1,
      );
      final r1 = await tight.downloadPatched(
        patch: patchMeta(pBytes),
        base: baseFile,
        fileName: 'a.apk',
        sha256: _sha(targetBytes),
        expectedSize: targetBytes.length,
        urls: [u('one', 'p.bin')],
      );
      expect(r1, isA<DownloadFailed>());
      expectNoLeftovers();

      // Exact maxPatchBytes == pBytes.length -> patch downloaded and target built.
      final exact = ApkDownloader(
        http: FakeHttp({'https://one/p.bin': fileRoute(pBytes)}),
        directory: dir,
        retriesPerUrl: 0,
        maxPatchBytes: pBytes.length,
      );
      final r2 = await exact.downloadPatched(
        patch: patchMeta(pBytes),
        base: baseFile,
        fileName: 'a.apk',
        sha256: _sha(targetBytes),
        expectedSize: targetBytes.length,
        urls: [u('one', 'p.bin')],
      );
      expect(r2, isA<DownloadDone>());
      expect(_sha((r2 as DownloadDone).file.readAsBytesSync()), _sha(targetBytes));
    });
  });

  group('P1-2: downloadPatched shares target path lock with download', () {
    test('concurrent full download and downloadPatched on same target never share .part', () async {
      final fullBytes = List<int>.generate(64, (i) => (i * 7) & 255);
      final patchedTarget = utf8.encode('patched target from delta path for shared.apk');
      final patchBytes = deltaPatch(baseBytes, patchedTarget, [deltaData(patchedTarget), deltaEnd]);
      final firstHalf = fullBytes.sublist(0, 32);
      final secondHalf = fullBytes.sublist(32);
      final controller = StreamController<List<int>>();

      final http = FakeHttp({
        'https://one/shared.apk': (_, _) =>
            UpdateHttpResponse(status: 200, contentLength: fullBytes.length, body: controller.stream),
        'https://one/p.bin': fileRoute(patchBytes),
      });
      final verifiedHashes = <String>[];
      final d = ApkDownloader(
        http: http,
        directory: dir,
        retriesPerUrl: 0,
        hasher: (f) async {
          final h = _sha(await f.readAsBytes());
          verifiedHashes.add(h);
          return h;
        },
      );

      var fullFinished = false;
      var patchFinished = false;
      final fullFuture = d
          .download(
            fileName: 'shared.apk',
            sha256: _sha(fullBytes),
            expectedSize: fullBytes.length,
            urls: [u('one', 'shared.apk')],
          )
          .then((r) {
            fullFinished = true;
            return r;
          });
      controller.add(firstHalf);
      // Wait until first half is flushed to shared.apk.part.
      final partFile = File('${dir.path}/shared.apk.part');
      for (var i = 0; i < 200 && (!partFile.existsSync() || partFile.lengthSync() < firstHalf.length); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(partFile.existsSync(), isTrue);
      expect(partFile.lengthSync(), firstHalf.length);

      final patchFuture = d
          .downloadPatched(
            patch: patchMeta(patchBytes),
            base: baseFile,
            fileName: 'shared.apk',
            sha256: _sha(patchedTarget),
            expectedSize: patchedTarget.length,
            urls: [u('one', 'p.bin')],
          )
          .then((r) {
            patchFinished = true;
            return r;
          });

      // Give downloadPatched ample time to fetch its patch (HTTP request issued)
      // and attempt the target build while full download still holds target lock.
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(http.urls, contains('https://one/p.bin'), reason: 'patch download ran independently');
      expect(patchFinished, isFalse, reason: 'delta build must wait on target path lock');
      expect(fullFinished, isFalse);

      controller.add(secondHalf);
      await controller.close();
      final fullRes = await fullFuture.timeout(const Duration(seconds: 10));
      final patchRes = await patchFuture.timeout(const Duration(seconds: 10));

      expect(fullRes, isA<DownloadDone>());
      expect(
        verifiedHashes,
        contains(_sha(fullBytes)),
        reason: 'full download verified fullBytes SHA inside target lock',
      );
      expect(patchRes, isA<DownloadDone>());
      expect(
        _sha((patchRes as DownloadDone).file.readAsBytesSync()),
        _sha(patchedTarget),
        reason: 'final file after serialized delta build is exact patched SHA-256',
      );
      expect(partFile.existsSync(), isFalse);
      expect(dir.listSync().where((e) => e.path.endsWith('.part') || e.path.contains('.p')), isEmpty);
    });

    test('two concurrent downloadPatched tasks on same target file name both verify SHA-256', () async {
      final t1 = utf8.encode('patched output ONE --------------------------------');
      final t2 = utf8.encode('patched output TWO different length content ........');
      final p1 = deltaPatch(baseBytes, t1, [deltaData(t1), deltaEnd]);
      final p2 = deltaPatch(baseBytes, t2, [deltaData(t2), deltaEnd]);
      final http = FakeHttp({'https://one/common.bin': fileRoute(p1), 'https://two/common.bin': fileRoute(p2)});
      final d = ApkDownloader(http: http, directory: dir, retriesPerUrl: 0);
      final results = await Future.wait([
        d.downloadPatched(
          patch: patchMeta(p1, name: 'common.bin'),
          base: baseFile,
          fileName: 'same.apk',
          sha256: _sha(t1),
          expectedSize: t1.length,
          urls: [u('one', 'common.bin')],
        ),
        d.downloadPatched(
          patch: patchMeta(p2, name: 'common.bin'),
          base: baseFile,
          fileName: 'same.apk',
          sha256: _sha(t2),
          expectedSize: t2.length,
          urls: [u('two', 'common.bin')],
        ),
      ]);
      expect(results.every((r) => r is DownloadDone), isTrue, reason: 'both delta builds succeed serially');
      final finalSha = _sha(File('${dir.path}/same.apk').readAsBytesSync());
      expect([_sha(t1), _sha(t2)], contains(finalSha));
      expect(File('${dir.path}/same.apk.part').existsSync(), isFalse);
      expect(dir.listSync().where((e) => e.path.endsWith('.part') || e.path.endsWith('.patch')), isEmpty);
    });

    test('different target file names are not unnecessarily blocked by a stalled download', () async {
      final cBytes = utf8.encode('independent third file');
      final pBytes = deltaPatch(baseBytes, cBytes, [deltaData(cBytes), deltaEnd]);
      final slowController = StreamController<List<int>>();
      final slowBody = List.filled(64, 3);
      final http = FakeHttp({
        'https://one/stalled.apk': (_, _) =>
            UpdateHttpResponse(status: 200, contentLength: slowBody.length, body: slowController.stream),
        'https://one/b.apk': fileRoute(targetBytes),
        'https://one/p.bin': fileRoute(pBytes),
      });
      final d = ApkDownloader(http: http, directory: dir, retriesPerUrl: 0);

      final aFuture = d.download(
        fileName: 'stalled.apk',
        sha256: _sha(slowBody),
        expectedSize: slowBody.length,
        urls: [u('one', 'stalled.apk')],
      );
      slowController.add(slowBody.sublist(0, 16));
      await Future<void>.delayed(const Duration(milliseconds: 40));

      // Different file names must finish while stalled.apk still holds its own lock.
      final bRes = await d
          .download(fileName: 'b.apk', sha256: _sha(targetBytes), urls: [u('one', 'b.apk')])
          .timeout(const Duration(seconds: 3));
      final cRes = await d
          .downloadPatched(
            patch: patchMeta(pBytes),
            base: baseFile,
            fileName: 'c.apk',
            sha256: _sha(cBytes),
            expectedSize: cBytes.length,
            urls: [u('one', 'p.bin')],
          )
          .timeout(const Duration(seconds: 3));
      expect(bRes, isA<DownloadDone>());
      expect(_sha((bRes as DownloadDone).file.readAsBytesSync()), _sha(targetBytes));
      expect(cRes, isA<DownloadDone>());
      expect(_sha((cRes as DownloadDone).file.readAsBytesSync()), _sha(cBytes));

      slowController.add(slowBody.sublist(16));
      await slowController.close();
      final aRes = await aFuture.timeout(const Duration(seconds: 3));
      expect(aRes, isA<DownloadDone>());
      expect(_sha((aRes as DownloadDone).file.readAsBytesSync()), _sha(slowBody));
    });

    test('lock is released after failure/cancel so later tasks complete and verify SHA-256', () async {
      // 1) downloadPatched failing from oversized header, then normal download succeeds on same fileName.
      final badP = tinyHeaderPatch(baseBytes, _sha(targetBytes), maxApkDownloadBytes + 1);
      final goodP = deltaPatch(baseBytes, targetBytes, [deltaData(targetBytes), deltaEnd]);
      final fullApk = utf8.encode('full download after delta failure');
      final d = ApkDownloader(
        http: FakeHttp({
          'https://one/bad.bin': fileRoute(badP),
          'https://one/good.bin': fileRoute(goodP),
          'https://one/full.apk': fileRoute(fullApk),
          'https://one/badsum.apk': fileRoute(List.filled(fullApk.length, 0xEE)),
        }),
        directory: dir,
        retriesPerUrl: 0,
      );

      final f1 = await d.downloadPatched(
        patch: patchMeta(badP, name: 'bad.bin'),
        base: baseFile,
        fileName: 'reuse.apk',
        sha256: _sha(targetBytes),
        urls: [u('one', 'bad.bin')],
      );
      expect(f1, isA<DownloadFailed>());
      expectNoLeftovers();

      final ok1 = await d
          .download(fileName: 'reuse.apk', sha256: _sha(fullApk), urls: [u('one', 'full.apk')])
          .timeout(const Duration(seconds: 5));
      expect(ok1, isA<DownloadDone>());
      expect(_sha((ok1 as DownloadDone).file.readAsBytesSync()), _sha(fullApk));
      await File('${dir.path}/reuse.apk').delete();

      // 2) Full download checksum failure, then downloadPatched succeeds on same fileName.
      final f2 = await d.download(fileName: 'reuse.apk', sha256: _sha(fullApk), urls: [u('one', 'badsum.apk')]);
      expect(f2, isA<DownloadFailed>());
      final ok2 = await d
          .downloadPatched(
            patch: patchMeta(goodP, name: 'good.bin'),
            base: baseFile,
            fileName: 'reuse.apk',
            sha256: _sha(targetBytes),
            expectedSize: targetBytes.length,
            urls: [u('one', 'good.bin')],
          )
          .timeout(const Duration(seconds: 5));
      expect(ok2, isA<DownloadDone>());
      expect(_sha((ok2 as DownloadDone).file.readAsBytesSync()), _sha(targetBytes));

      // 3) Cancelled downloadPatched releases lock too.
      final cancel = CancelToken()..cancel();
      final cancelled = await d.downloadPatched(
        patch: patchMeta(goodP, name: 'good.bin'),
        base: baseFile,
        fileName: 'cancelled.apk',
        sha256: _sha(targetBytes),
        expectedSize: targetBytes.length,
        cancel: cancel,
        urls: [u('one', 'good.bin')],
      );
      expect(cancelled, isA<DownloadCancelled>());
      final afterCancel = await d
          .download(fileName: 'cancelled.apk', sha256: _sha(fullApk), urls: [u('one', 'full.apk')])
          .timeout(const Duration(seconds: 5));
      expect(afterCancel, isA<DownloadDone>());
      expect(_sha((afterCancel as DownloadDone).file.readAsBytesSync()), _sha(fullApk));
    });
  });

  group('P2: parseGithubRelease draft field type validation', () {
    Map<String, Object?> baseRelease() => {
      'tag_name': 'v2.7.0',
      'name': 'Zichuan 2.7.0',
      'body': 'notes',
      'published_at': '2026-12-20T00:00:00Z',
      'html_url': 'https://github.com/giangnam728828-rgb/zichuan-assistant/releases/tag/v2.7.0',
      'assets': [
        {
          'name': 'zichuan-assistant-2.7.0.apk',
          'browser_download_url': 'https://github.com/giangnam728828-rgb/zichuan-assistant/releases/download/v2.7.0/zichuan-assistant-2.7.0.apk',
          'size': 1024,
        },
      ],
    };

    test('draft omitted keeps compatible behavior; draft false accepted and parsed normally', () {
      final omitted = parseGithubRelease(baseRelease());
      expect(omitted.version.name, '2.7.0');
      expect(omitted.tag, 'v2.7.0');
      expect(omitted.apkFor(ApkFlavor.arm64)?.name, 'zichuan-assistant-2.7.0.apk');
      expect(omitted.notes, 'notes');
      expect(omitted.pageUrl?.host, 'github.com');

      final explicitFalse = parseGithubRelease({...baseRelease(), 'draft': false});
      expect(explicitFalse.version.name, '2.7.0');
      expect(explicitFalse.apks.keys, omitted.apks.keys);
    });

    test('draft true is refused', () {
      expect(() => parseGithubRelease({...baseRelease(), 'draft': true}), throwsFormatException);
    });

    test('draft present with string, number, bool-like, list, map or null is refused (whole release)', () {
      final nonBool = <Object?>[
        'true',
        'false',
        '',
        'yes',
        0,
        1,
        -1,
        0.0,
        1.5,
        <Object?>[],
        <Object?>[false],
        <String, Object?>{},
        null,
      ];
      expect(nonBool.length, greaterThan(8));
      for (final v in nonBool) {
        expect(() => parseGithubRelease({...baseRelease(), 'draft': v}), throwsFormatException, reason: 'draft=$v');
      }
    });
  });
}
