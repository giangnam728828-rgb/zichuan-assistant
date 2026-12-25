// ZA-P0-PR3-REVIEW-FIX-002: cached target file must satisfy limitBytes,
// expectedSize (when given) and SHA-256 before reuse as DownloadDone.

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dsh_app/update/downloader.dart';
import 'package:dsh_app/update/release.dart';
import 'package:dsh_app/update/update_config.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

String _sha(List<int> b) => sha256.convert(b).toString();

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('dsh_pr3_fix002_cache_'));
  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  DownloadUrl u(String host, [String path = 'a.apk']) =>
      DownloadUrl(Uri.parse('https://$host/$path'), mirrorId: host, label: host);

  group('REVIEW-FIX-002: cached file size + SHA-256 guard', () {
    test('1. cached SHA correct but actual length > maxBytes: refuse reuse and never deliver', () async {
      final cachedBytes = List<int>.filled(80, 5);
      final cacheSha = _sha(cachedBytes);
      File('${dir.path}/a.apk').writeAsBytesSync(cachedBytes);
      // Network unavailable -> must fail closed, never return the oversized cache.
      final offline = FakeHttp();
      final offlineRes = await ApkDownloader(
        http: offline,
        directory: dir,
        maxBytes: 64,
        retriesPerUrl: 0,
      ).download(fileName: 'a.apk', sha256: cacheSha, urls: [u('one')]);
      expect(offlineRes, isA<DownloadFailed>());
      expect(offline.requests, isNotEmpty, reason: 'oversize cache not reused, fell through to download');
      expect(File('${dir.path}/a.apk').existsSync(), isFalse, reason: 'invalid oversize cache deleted');

      // And with a valid network source: never returns DownloadDone(from: null) for bad cache.
      final goodBytes = List<int>.filled(40, 7);
      File('${dir.path}/a.apk').writeAsBytesSync(cachedBytes);
      final http = FakeHttp({'https://one/a.apk': fileRoute(goodBytes)});
      final res = await ApkDownloader(
        http: http,
        directory: dir,
        maxBytes: 64,
        retriesPerUrl: 0,
      ).download(fileName: 'a.apk', sha256: _sha(goodBytes), expectedSize: goodBytes.length, urls: [u('one')]);
      expect(res, isA<DownloadDone>());
      final done = res as DownloadDone;
      expect(done.from, isNotNull, reason: 'came from network, not cache reuse');
      expect(_sha(done.file.readAsBytesSync()), _sha(goodBytes));
      expect(done.file.lengthSync(), lessThanOrEqualTo(64));
    });

    test('1b. expectedSize == null still refuses cached file exceeding maxBytes', () async {
      final cachedBytes = List<int>.filled(65, 1);
      final cacheSha = _sha(cachedBytes);
      File('${dir.path}/a.apk').writeAsBytesSync(cachedBytes);
      final res = await ApkDownloader(
        http: FakeHttp(),
        directory: dir,
        maxBytes: 64,
        retriesPerUrl: 0,
      ).download(fileName: 'a.apk', sha256: cacheSha, expectedSize: null, urls: const []);
      expect(res, isA<DownloadFailed>(), reason: 'expectedSize=null still enforces absolute maxBytes on cache');
      expect(File('${dir.path}/a.apk').existsSync(), isFalse);
    });

    test('2. cached SHA correct and actual length == maxBytes: allowed through hash verification', () async {
      final exactBytes = List<int>.generate(64, (i) => (i * 13) & 255);
      final exactSha = _sha(exactBytes);
      final http = FakeHttp();
      var verifiedCallbacks = 0;
      // a) expectedSize == null, length == limitBytes
      File('${dir.path}/a.apk').writeAsBytesSync(exactBytes);
      final resNull = await ApkDownloader(http: http, directory: dir, maxBytes: 64).download(
        fileName: 'a.apk',
        sha256: exactSha,
        expectedSize: null,
        onVerifying: () => verifiedCallbacks++,
        urls: [u('one')],
      );
      expect(resNull, isA<DownloadDone>());
      expect((resNull as DownloadDone).from, isNull, reason: 'reused exact-cap cached file');
      expect(http.requests, isEmpty);
      expect(verifiedCallbacks, 1);

      // b) expectedSize == limitBytes as well
      final resMatch = await ApkDownloader(
        http: http,
        directory: dir,
        maxBytes: 64,
      ).download(fileName: 'a.apk', sha256: exactSha, expectedSize: 64, urls: [u('one')]);
      expect(resMatch, isA<DownloadDone>());
      expect(http.requests, isEmpty);
      expect(_sha(File('${dir.path}/a.apk').readAsBytesSync()), exactSha);
    });

    test('3. cached SHA correct but length != expectedSize: refuse reuse and redownload', () async {
      // Expected metadata says 40 bytes, but cached file is 48 bytes of different content.
      final goodBytes = List<int>.generate(40, (i) => (i * 3) & 255);
      final wrongCache = List<int>.generate(48, (i) => i & 255);
      final http = FakeHttp({'https://one/a.apk': fileRoute(goodBytes)});
      File('${dir.path}/a.apk').writeAsBytesSync(wrongCache);

      // 3a) Call whose expectedSha equals cached file's sha, but expectedSize (40) disagrees with length (48):
      final mismatch = await ApkDownloader(
        http: FakeHttp(),
        directory: dir,
        maxBytes: 64,
        retriesPerUrl: 0,
      ).download(fileName: 'a.apk', sha256: _sha(wrongCache), expectedSize: 40, urls: const []);
      expect(mismatch, isA<DownloadFailed>(), reason: 'cache length 48 != expectedSize 40, must not reuse');

      // 3b) Normal redownload replaces mismatched cache with exact expected file.
      File('${dir.path}/a.apk').writeAsBytesSync(wrongCache);
      final res = await ApkDownloader(
        http: http,
        directory: dir,
        maxBytes: 64,
      ).download(fileName: 'a.apk', sha256: _sha(goodBytes), expectedSize: goodBytes.length, urls: [u('one')]);
      expect(res, isA<DownloadDone>());
      expect((res as DownloadDone).from, isNotNull);
      expect(_sha(res.file.readAsBytesSync()), _sha(goodBytes));
      expect(res.file.lengthSync(), 40);
      expect(File('${dir.path}/a.apk.part').existsSync(), isFalse);
    });

    test('4. cached length and SHA both correct: reused normally with zero HTTP requests', () async {
      final goodBytes = List<int>.generate(50, (i) => (i * 11) & 255);
      final http = FakeHttp({'https://one/a.apk': fileRoute(List.filled(50, 0xFF))});
      File('${dir.path}/a.apk').writeAsBytesSync(goodBytes);
      final res = await ApkDownloader(
        http: http,
        directory: dir,
        maxBytes: 64,
      ).download(fileName: 'a.apk', sha256: _sha(goodBytes), expectedSize: goodBytes.length, urls: [u('one')]);
      expect(res, isA<DownloadDone>());
      expect((res as DownloadDone).from, isNull);
      expect(http.requests, isEmpty, reason: 'valid cache never triggers network request');
      expect(_sha(res.file.readAsBytesSync()), _sha(goodBytes));
    });

    test('5. after oversize cache is rejected, subsequent normal download obtains correct file', () async {
      final oversize = List<int>.filled(100, 9);
      final goodBytes = List<int>.generate(32, (i) => (255 - i) & 255);
      File('${dir.path}/a.apk').writeAsBytesSync(oversize);

      // First attempt offline fails and deletes invalid cache.
      final d = ApkDownloader(
        http: FakeHttp({'https://one/a.apk': fileRoute(goodBytes)}),
        directory: dir,
        maxBytes: 64,
        retriesPerUrl: 0,
      );
      final offline = await ApkDownloader(
        http: FakeHttp(),
        directory: dir,
        maxBytes: 64,
        retriesPerUrl: 0,
      ).download(fileName: 'a.apk', sha256: _sha(oversize), expectedSize: null, urls: [u('two')]);
      expect(offline, isA<DownloadFailed>());
      expect(File('${dir.path}/a.apk').existsSync(), isFalse);

      // Subsequent normal download succeeds and SHA-256 matches.
      final res = await d.download(
        fileName: 'a.apk',
        sha256: _sha(goodBytes),
        expectedSize: goodBytes.length,
        urls: [u('one')],
      );
      expect(res, isA<DownloadDone>());
      final f = (res as DownloadDone).file;
      expect(f.lengthSync(), goodBytes.length);
      expect(_sha(f.readAsBytesSync()), _sha(goodBytes));
    });

    test('6. Patch call path uses independent maxPatchBytes (never inherits APK 768 MiB / maxBytes)', () async {
      final base = utf8Bytes('base');
      final targetBytes = utf8Bytes('target');
      final patchBytes = deltaPatch(base, targetBytes, [deltaData(targetBytes), deltaEnd]);
      final baseFile = File('${dir.path}/base.apk')..writeAsBytesSync(base);

      // maxBytes (APK) large = 768 MiB default (or custom 512); maxPatchBytes small = 64.
      // Declare patch.size inside APK limit but above maxPatchBytes: refused before HTTP.
      final http = FakeHttp({'https://one/p.bin': fileRoute(patchBytes)});
      final d = ApkDownloader(http: http, directory: dir, maxBytes: 1024, maxPatchBytes: 64, retriesPerUrl: 0);
      expect(d.maxBytes, 1024);
      expect(d.maxPatchBytes, 64);

      final res = await d.downloadPatched(
        patch: ReleasePatch(from: _sha(base), name: 'p.bin', size: 65, sha256: _sha(patchBytes)),
        base: baseFile,
        fileName: 'out.apk',
        sha256: _sha(targetBytes),
        expectedSize: targetBytes.length,
        urls: [u('one', 'p.bin')],
      );
      expect(res, isA<DownloadFailed>());
      expect(http.requests, isEmpty, reason: 'patch.size 65 > maxPatchBytes 64 refused even though < maxBytes 1024');

      // Default patch ceiling is 512 MiB, distinct from default APK 768 MiB.
      final defaults = ApkDownloader(http: FakeHttp(), directory: dir);
      expect(defaults.maxBytes, maxApkDownloadBytes);
      expect(defaults.maxPatchBytes, maxPatchDownloadBytes);
      expect(maxPatchDownloadBytes, lessThan(maxApkDownloadBytes));
    });
  });
}

List<int> utf8Bytes(String s) => utf8.encode(s);
