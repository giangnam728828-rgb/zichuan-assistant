// ZA-P0-PR3: absolute size cap, HTTP Range/206 validation, resume fallback,
// temp-file isolation/cleanup, and cross-file checksum consistency.

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dsh_app/update/downloader.dart';
import 'package:dsh_app/update/release.dart';
import 'package:dsh_app/update/update_config.dart';
import 'package:dsh_app/update/update_http.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

final _bytes = List<int>.generate(64, (i) => (i * 31) & 255);
final _digest = sha256.convert(_bytes).toString();

DownloadUrl _u(String host, [String path = 'a.apk']) =>
    DownloadUrl(Uri.parse('https://$host/$path'), mirrorId: host, label: host);

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('dsh_pr3_download_'));
  tearDown(() => dir.deleteSync(recursive: true));

  group('E: absolute APK (768 MiB) and Patch (512 MiB) download size limits', () {
    test('hard limit constants are 768 MiB APK / 512 MiB Patch and defaults use them separately', () {
      expect(maxApkDownloadBytes, 768 * 1024 * 1024);
      expect(maxPatchDownloadBytes, 512 * 1024 * 1024);
      expect(maxDownloadBytes, maxPatchDownloadBytes);
      final d = ApkDownloader(http: FakeHttp(), directory: dir);
      expect(d.maxBytes, maxApkDownloadBytes);
      expect(d.maxPatchBytes, maxPatchDownloadBytes);
    });

    test('declared APK metadata size above 768 MiB is refused before any HTTP request and cleans part', () async {
      File('${dir.path}/a.apk.part').writeAsBytesSync([1, 2, 3]);
      final http = FakeHttp({'https://one/a.apk': fileRoute(_bytes)});
      final result = await ApkDownloader(
        http: http,
        directory: dir,
      ).download(fileName: 'a.apk', sha256: _digest, expectedSize: maxApkDownloadBytes + 1, urls: [_u('one')]);
      expect(result, isA<DownloadFailed>());
      expect(http.requests, isEmpty, reason: 'refused before download');
      expect(File('${dir.path}/a.apk.part').existsSync(), isFalse);
      expect(File('${dir.path}/a.apk').existsSync(), isFalse);
    });

    test('declared patch size above 512 MiB is refused before any HTTP request in downloadPatched', () async {
      final http = FakeHttp();
      final result = await ApkDownloader(http: http, directory: dir).downloadPatched(
        patch: ReleasePatch(from: _digest, name: 'p.bin', size: maxPatchDownloadBytes + 1, sha256: _digest),
        base: File('${dir.path}/base.apk')..writeAsBytesSync(_bytes),
        fileName: 'a.apk',
        sha256: _digest,
        urls: [_u('one', 'p.bin')],
      );
      expect(result, isA<DownloadFailed>());
      expect(http.requests, isEmpty);
      expect(File('${dir.path}/a.apk').existsSync(), isFalse);
    });

    test('Content-Length alone above cap is refused before reading body (no body bytes required)', () async {
      final http = FakeHttp({
        'https://one/a.apk': (_, _) => UpdateHttpResponse(
          status: 200,
          contentLength: maxApkDownloadBytes + 1,
          body: const Stream<List<int>>.empty(),
        ),
      });
      final result = await ApkDownloader(
        http: http,
        directory: dir,
        retriesPerUrl: 0,
      ).download(fileName: 'a.apk', sha256: _digest, urls: [_u('one')]);
      expect(result, isA<DownloadFailed>());
      expect(File('${dir.path}/a.apk.part').existsSync(), isFalse);
      expect(File('${dir.path}/a.apk').existsSync(), isFalse);
    });

    test('unknown size and missing Content-Length still counts chunks and aborts/cleans above limit', () async {
      final http = FakeHttp({
        'https://one/a.apk': (_, _) => UpdateHttpResponse(
          status: 200,
          body: Stream<List<int>>.fromIterable([List.filled(40, 1), List.filled(40, 2), List.filled(40, 3)]),
        ),
      });
      final result = await ApkDownloader(http: http, directory: dir, maxBytes: 64, retriesPerUrl: 0).download(
        fileName: 'a.apk',
        sha256: sha256.convert(List<int>.generate(120, (i) => 1)).toString(),
        urls: [_u('one')],
      );
      expect(result, isA<DownloadFailed>());
      expect(File('${dir.path}/a.apk').existsSync(), isFalse, reason: 'unfinished file never exposed as final');
      expect(File('${dir.path}/a.apk.part').existsSync(), isFalse, reason: 'partial file cleaned on cap exceed');
    });

    test('declared expectedSize mismatch with received byte count fails and never delivers file', () async {
      final http = FakeHttp({
        'https://one/a.apk': (_, _) => UpdateHttpResponse(
          status: 200,
          contentLength: _bytes.length,
          body: Stream<List<int>>.fromIterable([_bytes.sublist(0, 20)]),
        ),
      });
      final result = await ApkDownloader(
        http: http,
        directory: dir,
        retriesPerUrl: 0,
      ).download(fileName: 'a.apk', sha256: _digest, expectedSize: _bytes.length, urls: [_u('one')]);
      expect(result, isA<DownloadFailed>());
      expect(File('${dir.path}/a.apk').existsSync(), isFalse);
    });

    test('invalid expected SHA-256 or unsafe fileName never produces an installable file', () async {
      final badSha = await ApkDownloader(
        http: FakeHttp(),
        directory: dir,
      ).download(fileName: 'a.apk', sha256: '', urls: const []);
      final badName = await ApkDownloader(
        http: FakeHttp(),
        directory: dir,
      ).download(fileName: '../evil.apk', sha256: _digest, urls: const []);
      expect(badSha, isA<DownloadFailed>());
      expect(badName, isA<DownloadFailed>());
      expect(dir.listSync(), isEmpty);
    });
  });

  group('F: HTTP Range / 206 strict validation', () {
    Future<DownloadOutcome> runWithRoutes(Map<String, Route> routes, {List<DownloadUrl>? urls, int retries = 0}) =>
        ApkDownloader(http: FakeHttp(routes), directory: dir, retriesPerUrl: retries).download(
          fileName: 'a.apk',
          sha256: _digest,
          expectedSize: _bytes.length,
          urls: urls ?? [_u('one'), _u('two')],
        );

    test('valid 206 resumes from requested offset and verifies', () async {
      File('${dir.path}/a.apk.part').writeAsBytesSync(_bytes.sublist(0, 20));
      final result = await runWithRoutes({'https://one/a.apk': fileRoute(_bytes)});
      expect(result, isA<DownloadDone>());
      expect((result as DownloadDone).file.readAsBytesSync(), _bytes);
      expect(File('${dir.path}/a.apk.part').existsSync(), isFalse);
    });

    test('206 start mismatching requested offset is rejected and falls back with a clean part', () async {
      File('${dir.path}/a.apk.part').writeAsBytesSync(_bytes.sublist(0, 20));
      final http = FakeHttp({
        'https://one/a.apk': (_, _) => UpdateHttpResponse(
          status: 206,
          contentLength: 44,
          headers: const {'content-range': 'bytes 19-62/64'},
          body: Stream.value(_bytes.sublist(19)),
        ),
        'https://two/a.apk': fileRoute(_bytes),
      });
      final result = await ApkDownloader(
        http: http,
        directory: dir,
        retriesPerUrl: 0,
      ).download(fileName: 'a.apk', sha256: _digest, expectedSize: _bytes.length, urls: [_u('one'), _u('two')]);
      expect(result, isA<DownloadDone>());
      expect((result as DownloadDone).from!.mirrorId, 'two');
      expect(result.file.readAsBytesSync(), _bytes);
      expect(http.requests.first.$2['range'], 'bytes=20-');
      expect(http.requests.last.$2['range'], isNull, reason: 'bad part discarded before fallback');
    });

    test('206 boundary end=total-1 works while end >= total (inconsistent total) is rejected', () async {
      File('${dir.path}/a.apk.part').writeAsBytesSync(_bytes.sublist(0, 20));
      final result = await runWithRoutes({'https://one/a.apk': fileRoute(_bytes)});
      expect(result, isA<DownloadDone>());

      await File('${dir.path}/a.apk').delete();
      File('${dir.path}/a.apk.part').writeAsBytesSync(_bytes.sublist(0, 20));
      final bad = await runWithRoutes({
        'https://one/a.apk': (_, _) => UpdateHttpResponse(
          status: 206,
          contentLength: 44,
          headers: const {'content-range': 'bytes 20-64/64'},
          body: Stream.value(_bytes.sublist(20)),
        ),
        'https://two/a.apk': fileRoute(_bytes),
      });
      expect((bad as DownloadDone).from!.mirrorId, 'two');
      expect(bad.file.readAsBytesSync(), _bytes);
    });

    test('malformed or overflow Content-Range values are rejected without throwing', () async {
      for (final cr in [
        'bytes abc-def/64',
        'bytes 20-30', // missing total
        'bytes 20-30/*',
        'bytes 20-30/99999999999999999999999999',
        '99999999999999999999999999-100/101',
        'bytes 20-19/64',
        '',
      ]) {
        if (File('${dir.path}/a.apk').existsSync()) await File('${dir.path}/a.apk').delete();
        File('${dir.path}/a.apk.part').writeAsBytesSync(_bytes.sublist(0, 20));
        final result = await runWithRoutes({
          'https://one/a.apk': (_, _) => UpdateHttpResponse(
            status: 206,
            contentLength: 44,
            headers: {'content-range': cr},
            body: Stream.value(_bytes.sublist(20)),
          ),
          'https://two/a.apk': fileRoute(_bytes),
        });
        expect((result as DownloadDone).from!.mirrorId, 'two', reason: 'cr=$cr');
      }
    });

    test('206 body byte count shorter than Content-Range/contentLength fails and never delivers', () async {
      File('${dir.path}/a.apk.part').writeAsBytesSync(_bytes.sublist(0, 20));
      final result = await ApkDownloader(
        http: FakeHttp({
          'https://one/a.apk': (_, _) => UpdateHttpResponse(
            status: 206,
            contentLength: 44,
            headers: const {'content-range': 'bytes 20-63/64'},
            body: Stream.value(_bytes.sublist(20, 30)), // only 10 bytes, not 44
          ),
        }),
        directory: dir,
        retriesPerUrl: 0,
      ).download(fileName: 'a.apk', sha256: _digest, expectedSize: _bytes.length, urls: [_u('one')]);
      expect(result, isA<DownloadFailed>());
      expect(File('${dir.path}/a.apk').existsSync(), isFalse);
    });

    test('206 without having sent a Range request is refused', () async {
      final result = await runWithRoutes({
        'https://one/a.apk': (_, headers) {
          expect(headers['range'], isNull);
          return UpdateHttpResponse(
            status: 206,
            contentLength: _bytes.length,
            headers: {'content-range': 'bytes 0-${_bytes.length - 1}/${_bytes.length}'},
            body: Stream.value(_bytes),
          );
        },
      }, retries: 1);
      expect(result, isA<DownloadFailed>(), reason: 'server always answers unsolicited 206: must fail closed');
      expect(File('${dir.path}/a.apk').existsSync(), isFalse);
    });

    test('resume request answered with 200 overwrites from byte zero (never appends old part)', () async {
      File('${dir.path}/a.apk.part').writeAsBytesSync(List.filled(20, 99));
      final http = FakeHttp({'https://one/a.apk': fileRoute(_bytes, ranges: false)});
      final result = await ApkDownloader(
        http: http,
        directory: dir,
      ).download(fileName: 'a.apk', sha256: _digest, expectedSize: _bytes.length, urls: [_u('one')]);
      expect((result as DownloadDone).file.readAsBytesSync(), _bytes);
      expect(http.requests.single.$2['range'], 'bytes=20-');
    });
  });

  group('G: temporary file isolation and cleanup', () {
    test('APK and Patch with the exact same asset name never collide or delete final APK', () async {
      final base = utf8.encode('base apk content');
      final targetBytes = utf8.encode('target apk content built by patch');
      final patchBytes = deltaPatch(base, targetBytes, [deltaData(targetBytes), deltaEnd]);
      final patchName = 'identical.apk';
      final baseFile = File('${dir.path}/base.apk')..writeAsBytesSync(base);
      final http = FakeHttp({'https://one/$patchName': fileRoute(patchBytes)});

      final result = await ApkDownloader(http: http, directory: dir).downloadPatched(
        patch: ReleasePatch(
          from: sha256.convert(base).toString(),
          name: patchName,
          size: patchBytes.length,
          sha256: sha256.convert(patchBytes).toString(),
        ),
        base: baseFile,
        fileName: patchName, // same name for patch and target APK
        sha256: sha256.convert(targetBytes).toString(),
        expectedSize: targetBytes.length,
        urls: [DownloadUrl(Uri.parse('https://one/$patchName'), mirrorId: 'one', label: 'one')],
      );
      expect(result, isA<DownloadDone>());
      final done = result as DownloadDone;
      expect(done.file.readAsBytesSync(), targetBytes);
      expect(done.file.path, '${dir.path}/$patchName');
      expect(File('${dir.path}/$patchName.part').existsSync(), isFalse);
      expect(File('${dir.path}/$patchName.patch').existsSync(), isFalse, reason: 'patch download temp cleaned up');
      expect(dir.listSync().where((e) => e.path.endsWith('.part') || e.path.endsWith('.patch')), isEmpty);
    });

    test('concurrent downloads of the same file name do not corrupt each other', () async {
      final slow = utf8.encode(List.filled(40, 'slow chunk body ').join());
      Stream<List<int>> body() async* {
        for (var i = 0; i < slow.length; i += 32) {
          await Future<void>.delayed(const Duration(milliseconds: 1));
          yield slow.sublist(i, i + 32 > slow.length ? slow.length : i + 32);
        }
      }

      final http = FakeHttp({
        'https://one/shared.apk': (_, _) => UpdateHttpResponse(status: 200, contentLength: slow.length, body: body()),
      });
      final d = ApkDownloader(http: http, directory: dir, retriesPerUrl: 0);
      final results = await Future.wait([
        d.download(fileName: 'shared.apk', sha256: sha256.convert(slow).toString(), urls: [_u('one', 'shared.apk')]),
        d.download(fileName: 'shared.apk', sha256: sha256.convert(slow).toString(), urls: [_u('one', 'shared.apk')]),
      ]);
      expect(results.every((r) => r is DownloadDone), isTrue);
      expect(File('${dir.path}/shared.apk').readAsBytesSync(), slow);
      expect(File('${dir.path}/shared.apk.part').existsSync(), isFalse);
    });

    test('404, checksum failure and URL safety rejection leave no final or unverified part', () async {
      final nf = await ApkDownloader(
        http: FakeHttp({'https://one/a.apk': (_, _) => textResponse('no', status: 404)}),
        directory: dir,
        retriesPerUrl: 0,
      ).download(fileName: 'a.apk', sha256: _digest, urls: [_u('one')]);
      expect(nf, isA<DownloadFailed>());
      expect(File('${dir.path}/a.apk').existsSync(), isFalse);
      expect(File('${dir.path}/a.apk.part').existsSync(), isFalse);

      final badSum = await ApkDownloader(
        http: FakeHttp({'https://one/a.apk': fileRoute(List.filled(_bytes.length, 7))}),
        directory: dir,
        retriesPerUrl: 0,
      ).download(fileName: 'a.apk', sha256: _digest, urls: [_u('one')]);
      expect((badSum as DownloadFailed).failure, DownloadFailure.checksum);
      expect(dir.listSync(), isEmpty, reason: 'checksum-failed downloads cleaned');

      final unsafeHttp = FakeHttp({'http://evil.example/a.apk': fileRoute(_bytes)});
      final unsafe = await ApkDownloader(http: unsafeHttp, directory: dir).download(
        fileName: 'a.apk',
        sha256: _digest,
        urls: [DownloadUrl(Uri.parse('http://evil.example/a.apk'), mirrorId: null, label: 'evil')],
      );
      expect(unsafe, isA<DownloadFailed>());
      expect(unsafeHttp.requests, isEmpty);
    });
  });

  group('H: cross-file checksum consistency', () {
    DownloadUrl sumUrl(String host, String file) =>
        DownloadUrl(Uri.parse('https://$host/$file'), mirrorId: host, label: host);

    test('SHA256SUMS and SHA256SUMS.txt with same entry agree; conflicting hashes report conflict', () async {
      final agree = await fetchReleaseSha256(
        FakeHttp({
          'https://one/SHA256SUMS': (_, _) => textResponse('$_digest  a.apk\n'),
          'https://one/SHA256SUMS.txt': (_, _) => textResponse('$_digest  a.apk\n'),
        }),
        [
          [sumUrl('one', 'SHA256SUMS')],
          [sumUrl('one', 'SHA256SUMS.txt')],
        ],
        'a.apk',
      );
      expect(agree, (sha256: _digest, conflict: false));

      final conflict = await fetchReleaseSha256(
        FakeHttp({
          'https://one/SHA256SUMS': (_, _) => textResponse('$_digest  a.apk\n'),
          'https://one/SHA256SUMS.txt': (_, _) => textResponse('${'0' * 64}  a.apk\n'),
        }),
        [
          [sumUrl('one', 'SHA256SUMS')],
          [sumUrl('one', 'SHA256SUMS.txt')],
        ],
        'a.apk',
      );
      expect(conflict.sha256, isNull);
      expect(conflict.conflict, isTrue);
    });

    test('duplicate conflicting entry inside one sums file conflicts; identical duplicate is fine', () async {
      final conflict = await fetchReleaseSha256(
        FakeHttp({'https://one/SHA256SUMS': (_, _) => textResponse('$_digest  a.apk\n${'0' * 64}  a.apk\n')}),
        [
          [sumUrl('one', 'SHA256SUMS')],
        ],
        'a.apk',
      );
      expect(conflict.conflict, isTrue);

      final same = await fetchSha256FromSums(
        FakeHttp({'https://one/SHA256SUMS': (_, _) => textResponse('$_digest  a.apk\n$_digest  a.apk\n')}),
        [sumUrl('one', 'SHA256SUMS')],
        'a.apk',
      );
      expect(same, _digest);
    });

    test('SHA256SUMS.txt alone is sufficient to provide expected SHA-256', () async {
      final got = await fetchReleaseSha256(
        FakeHttp({'https://one/SHA256SUMS.txt': (_, _) => textResponse('$_digest *a.apk\n')}),
        [
          [sumUrl('one', 'SHA256SUMS')],
          [sumUrl('one', 'SHA256SUMS.txt')],
        ],
        'a.apk',
      );
      expect(got.sha256, _digest);
      expect(got.conflict, isFalse);
    });
  });
}
