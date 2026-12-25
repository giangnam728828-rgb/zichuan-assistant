// ZA-P0-PR3: asset naming/ABI mapping, ambiguity, tag/manifest/URL input validation,
// SHA256SUMS conflict rules and source-fallback for unavailable APK candidates.

import 'dart:convert';

import 'package:dsh_app/update/checker.dart';
import 'package:dsh_app/update/release.dart';
import 'package:dsh_app/update/update_config.dart';
import 'package:dsh_app/update/version.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

final _shaA = 'a' * 64;
final _shaB = 'b' * 64;

Map<String, Object?> _ghAsset(String name, {int? size = 100, String? digest, String? url}) => {
  'name': name,
  'size': ?size,
  'digest': ?(digest == null ? null : 'sha256:$digest'),
  'browser_download_url':
      url ?? 'https://github.com/giangnam728828-rgb/zichuan-assistant/releases/download/v1.2.0/$name',
};

ReleaseInfo _parseGh(List<Map<String, Object?>> assets, {String tag = 'v1.2.0'}) =>
    parseGithubRelease({'tag_name': tag, 'name': 'Release $tag', 'draft': false, 'assets': assets});

void main() {
  group('A: brand release assets and ABI mapping', () {
    test('recognises zichuan-assistant-<version>.apk as arm64-only (never universal, never x64)', () {
      final r = _parseGh([
        _ghAsset('zichuan-assistant-1.2.0.apk', size: 637349997, digest: _shaA),
        _ghAsset('zichuan-assistant-1.2.0.zip'),
        _ghAsset('SHA256SUMS.txt'),
      ]);
      expect(r.apkFor(ApkFlavor.arm64)?.name, 'zichuan-assistant-1.2.0.apk');
      expect(r.apkFor(ApkFlavor.arm64)?.size, 637349997);
      expect(r.apkFor(ApkFlavor.x64), isNull, reason: 'bare brand APK is proven arm64-only by build-apk.sh');
      expect(r.apkFor(null), isNull);
    });

    test('brand explicit ABI assets map to their exact flavors and beat bare brand APK in any order', () {
      final assets = [
        _ghAsset('zichuan-assistant-1.2.0.apk'),
        _ghAsset('zichuan-assistant-1.2.0-x64.apk'),
        _ghAsset('zichuan-assistant-1.2.0-arm64.apk'),
      ];
      for (final list in [assets, assets.reversed.toList()]) {
        final r = _parseGh(list);
        expect(r.apkFor(ApkFlavor.arm64)!.name, 'zichuan-assistant-1.2.0-arm64.apk');
        expect(r.apkFor(ApkFlavor.x64)!.name, 'zichuan-assistant-1.2.0-x64.apk');
      }
    });

    test('supports both SHA256SUMS and SHA256SUMS.txt and keeps legacy dsh-go APKs working', () {
      final r = _parseGh([
        _ghAsset('dsh-go-1.2.0-arm64.apk', digest: _shaA),
        _ghAsset('dsh-go-1.2.0-x64.apk', digest: _shaB),
        _ghAsset('SHA256SUMS'),
        _ghAsset('SHA256SUMS.txt'),
      ]);
      expect(r.apkFor(ApkFlavor.arm64)!.name, 'dsh-go-1.2.0-arm64.apk');
      expect(r.apkFor(ApkFlavor.x64)!.name, 'dsh-go-1.2.0-x64.apk');
      expect(r.checksumsUrl.toString(), endsWith('/SHA256SUMS'));
      expect(r.checksumFileUrls.map((u) => u.pathSegments.last), ['SHA256SUMS', 'SHA256SUMS.txt']);
    });

    test('zip, checksum and unrelated non-APK assets are never recognised as APKs', () {
      final r = _parseGh([
        _ghAsset('zichuan-assistant-1.2.0.zip'),
        _ghAsset('dsh-go-1.2.0-arm64.apk.zip'),
        _ghAsset('SHA256SUMS'),
        _ghAsset('SHA256SUMS.txt'),
        _ghAsset('update.json'),
        _ghAsset('zichuan-assistant-1.2.0.apk.txt'),
      ]);
      expect(r.apks, isEmpty);
    });

    test('conflicting same-architecture candidates are rejected, never last-wins', () {
      final r = _parseGh([
        _ghAsset('dsh-go-1.2.0-arm64.apk', size: 100, digest: _shaA),
        _ghAsset('dsh-go-1.2.0-arm64.apk', size: 200, digest: _shaB),
        _ghAsset('dsh-go-1.2.0-x64.apk'),
      ]);
      expect(r.apkFor(ApkFlavor.arm64), isNull, reason: 'ambiguous arm64 candidates rejected');
      expect(r.apkFor(ApkFlavor.x64), isNotNull, reason: 'unrelated flavor still parses');

      // Order reversal must not change the outcome either.
      final reversed = _parseGh(
        [
          _ghAsset('zichuan-assistant-1.2.0-arm64.apk', size: 100, digest: _shaA),
          _ghAsset('zichuan-assistant-1.2.0-x64.apk', size: 300, digest: _shaA),
          _ghAsset('zichuan-assistant-1.2.1-arm64.apk', size: 100, digest: _shaA),
        ].reversed.toList(),
      );
      expect(reversed.apkFor(ApkFlavor.arm64), isNull);
    });

    test('identical duplicate entries deduplicate deterministically', () {
      final r = _parseGh([_ghAsset('zichuan-assistant-1.2.0.apk'), _ghAsset('zichuan-assistant-1.2.0.apk')]);
      expect(r.apkFor(ApkFlavor.arm64)!.name, 'zichuan-assistant-1.2.0.apk');
    });
  });

  group('C: Tag, filename, URL and manifest input validation', () {
    test('rejects unsafe tags in GitHub releases and manifests', () {
      final badTags = [
        'v1.2.0/../../etc',
        'v1.2.0/..',
        '..',
        '.',
        'v1.2.0\\evil',
        'v1.2.0?next=x',
        'v1.2.0#frag',
        'v1.2.0%2f..%2f',
        'v1.2.0%5cx',
        'v1.2.0 extra',
        'v1.2.0?download=1',
      ];
      for (final tag in badTags) {
        expect(() => _parseGh(const [], tag: tag), throwsFormatException, reason: 'github tag $tag');
        expect(
          () => parseUpdateManifest({'version': '1.2.0', 'tag': tag}),
          throwsFormatException,
          reason: 'manifest tag $tag',
        );
      }
      // Omitted tag defaults safely to v<version>.
      expect(parseUpdateManifest({'version': '1.2.0'}).tag, 'v1.2.0');
    });

    test('rejects encoded traversal and non-plain filenames including encoded separators', () {
      for (final name in [
        '../a.apk',
        'a/b.apk',
        'a\\b.apk',
        '.hidden',
        '..%2f..%2fa.apk',
        'a%2fb.apk',
        'a%5cb.apk',
        '%2e%2e%2fa.apk',
      ]) {
        final r = parseUpdateManifest({
          'version': '1.2.0',
          'assets': {
            'arm64': {'name': name, 'size': 10},
          },
        });
        expect(r.apks, isEmpty, reason: name);
      }
    });

    test('top-level field types are checked with FormatException, not TypeError escapes', () {
      for (final bad in [
        {'assets': []},
        {'assets': 'x'},
        {'patches': []},
        {'notesByLocale': 'zh'},
        {'version': 123},
        {'version': true},
        {'tag': 12},
        {'notesByLocale': null, 'schema': '1'},
      ]) {
        expect(() => parseUpdateManifest({'version': '1.2.0', ...bad}), throwsFormatException, reason: '$bad');
      }
      expect(() => parseGithubRelease({'tag_name': 'v1.2.0', 'assets': 'nope'}), throwsFormatException);
      expect(() => parseUpdateManifest(jsonDecode('{"version":"1.2.0","assets":[]}')), throwsFormatException);
    });

    test('size must be a non-negative integer; strings, negatives and decimals are rejected', () {
      for (final badSize in <Object?>['100', -1, 1.5, 1.0, true, <Object?>[]]) {
        final m = parseUpdateManifest(
          jsonDecode(
            jsonEncode({
              'version': '1.2.0',
              'assets': {
                'arm64': {'name': 'a.apk', 'size': badSize, 'url': 'https://dl.example.com/a.apk'},
              },
            }),
          ),
        );
        expect(m.apkFor(ApkFlavor.arm64), isNull, reason: 'manifest size $badSize');

        final g = _parseGh([_ghAsset('dsh-go-1.2.0-arm64.apk', size: null)..['size'] = badSize]);
        expect(g.apkFor(ApkFlavor.arm64), isNull, reason: 'github size $badSize');
      }
      // Zero and absent size remain valid (size unknown or 0 bytes).
      final ok = parseUpdateManifest({
        'version': '1.2.0',
        'assets': {
          'arm64': {'name': 'a.apk', 'size': 0},
          'x64': {'name': 'b.apk'},
        },
      });
      expect(ok.apkFor(ApkFlavor.arm64)!.size, 0);
      expect(ok.apkFor(ApkFlavor.x64)!.size, isNull);
    });

    test('schema defaults to compatible behavior; present schema must be supported integer 1', () {
      expect(parseUpdateManifest({'version': '1.2.0'}).version.name, '1.2.0');
      expect(parseUpdateManifest({'schema': 1, 'version': '1.2.0'}).version.name, '1.2.0');
      for (final badSchema in <Object?>[2, 0, -1, 1.5, 1.0, '1', true]) {
        expect(
          () => parseUpdateManifest(jsonDecode(jsonEncode({'schema': badSchema, 'version': '1.2.0'}))),
          throwsFormatException,
          reason: 'schema $badSchema',
        );
      }
    });

    test('sha256 wrong type or malformed hex rejects candidate; optional fields absent still parse', () {
      final r = parseUpdateManifest({
        'version': '1.2.0',
        'assets': {
          'arm64': {'name': 'a.apk', 'sha256': 'not-a-hash'},
          'x64': {'name': 'b.apk', 'sha256': 42},
        },
      });
      expect(r.apks, isEmpty);
      // Optional fields all omitted: still a valid ReleaseInfo.
      final minimal = parseUpdateManifest({'version': '1.2.0'});
      expect(minimal.title, isNull);
      expect(minimal.publishedAt, isNull);
      expect(minimal.patches, isEmpty);
      final ghMinimal = parseGithubRelease({'tag_name': 'v1.2.0'});
      expect(ghMinimal.tag, 'v1.2.0');
    });

    test('patches reject negative size and odd names without breaking other patches', () {
      final r = parseUpdateManifest({
        'version': '1.2.0',
        'patches': {
          'arm64': [
            {'from': _shaA, 'name': 'p1.bin', 'size': -5, 'sha256': _shaB},
            {'from': _shaA, 'name': 'p1.bin', 'size': 5.5, 'sha256': _shaB},
            {'from': _shaA, 'name': '../p1.bin', 'size': 5, 'sha256': _shaB},
            {'from': _shaA, 'name': 'good.bin', 'size': 5, 'sha256': _shaB},
          ],
        },
      });
      expect(r.patches[ApkFlavor.arm64]!.map((p) => p.name), ['good.bin']);
    });

    test('asset and checksum URLs reject non-HTTPS remote, userinfo, empty host and bad scheme', () {
      final badUrls = [
        'http://evil.example.com/a.apk',
        'https://user:pass@cdn.example.com/a.apk',
        'https:///a.apk',
        'http:///a.apk',
        'ftp://cdn.example.com/a.apk',
        'javascript:alert(1)',
      ];
      for (final u in badUrls) {
        final r = parseUpdateManifest({
          'version': '1.2.0',
          'assets': {
            'arm64': {'name': 'a.apk', 'url': u, 'size': 10},
          },
        });
        expect(r.apks, isEmpty, reason: u);
        final g = _parseGh([_ghAsset('dsh-go-1.2.0-arm64.apk', url: u), _ghAsset('SHA256SUMS', url: u)]);
        expect(g.apkFor(ApkFlavor.arm64), isNull, reason: u);
        expect(g.checksumsUrl, isNull, reason: u);
      }
      // Loopback HTTP remains allowed for local tests.
      final loop = parseUpdateManifest({
        'version': '1.2.0',
        'assets': {
          'arm64': {'name': 'a.apk', 'url': 'http://127.0.0.1:8765/a.apk', 'size': 10},
        },
      });
      expect(loop.apkFor(ApkFlavor.arm64)!.url.port, 8765);
      expect(isSafeUpdateUrl(Uri.parse('https://cdn.example.com/a.apk')), isTrue);
      expect(isSafeUpdateUrl(Uri.parse('http://localhost:8080/a.apk')), isTrue);
      expect(isSafeUpdateUrl(Uri.parse('http://[::1]:8080/a.apk')), isTrue);
      expect(isSafeUpdateUrl(Uri.parse('http://example.com/a.apk')), isFalse);
      expect(
        isSafeUpdateUrl(Uri.parse('http://127.evil.example.com/a.apk')),
        isFalse,
        reason: 'hostname starting with 127. is not an IPv4 loopback',
      );
      expect(isSafeUpdateUrl(Uri.parse('http://127.0.0.1/a.apk')), isTrue);
      expect(isSafeUpdateUrl(Uri.parse('http://127.0.0.256/a.apk')), isFalse);
    });
  });

  group('H: checksum parsing conflicts', () {
    test('same filename same hash collapses; same filename different hash throws FormatException', () {
      expect(parseSha256Sums('$_shaA  a.apk\n$_shaA *a.apk\n')['a.apk'], _shaA);
      expect(() => parseSha256Sums('$_shaA  a.apk\n$_shaB  a.apk\n'), throwsFormatException);
      expect(
        () => parseSha256Sums('$_shaB  a.apk\n$_shaA  a.apk\n'),
        throwsFormatException,
        reason: 'order independent',
      );
    });
  });

  group('B: source fallback when newer release lacks device APK', () {
    const sources = UpdateSources(
      mirrors: [
        UpdateMirror(id: 'mA', label: 'A', prefix: 'https://mirror-a.example/'),
        UpdateMirror(id: 'mB', label: 'B', prefix: 'https://mirror-b.example/'),
      ],
      useGithubApi: false,
    );
    final epA = 'https://mirror-a.example/https://github.com/$updateRepo/releases/latest/download/update.json';
    final epB = 'https://mirror-b.example/https://github.com/$updateRepo/releases/latest/download/update.json';

    String manifest(String version, Map<String, Object?> assets) =>
        jsonEncode({'schema': 1, 'version': version, 'tag': 'v$version', 'assets': assets});

    test('arm64: newer x64-only source A does not mask slightly older arm64 source B', () async {
      final http = FakeHttp({
        epA: (_, _) => textResponse(
          manifest('1.5.0', {
            'x64': {'name': 'z.apk', 'size': 10, 'sha256': _shaA},
          }),
        ),
        epB: (_, _) => textResponse(
          manifest('1.4.0', {
            'arm64': {'name': 'a.apk', 'size': 10, 'sha256': _shaA},
          }),
        ),
      });
      final res = await UpdateChecker(
        http: http,
        sources: sources,
      ).check(installed: AppVersion.tryParse('1.0.0'), flavor: ApkFlavor.arm64);
      expect(res, isA<CheckFound>());
      expect((res as CheckFound).release.version.name, '1.4.0');
      expect(http.urls, [epA, epB], reason: 'source priority order unchanged, A checked before B');
    });

    test('x64: newer arm64-only (bare brand) source A does not mask source B with x64 APK', () async {
      final http = FakeHttp({
        epA: (_, _) => textResponse(
          manifest('1.5.0', {
            'arm64': {'name': 'zichuan-assistant-1.5.0.apk', 'size': 10, 'sha256': _shaA},
          }),
        ),
        epB: (_, _) => textResponse(
          manifest('1.4.0', {
            'x64': {'name': 'x.apk', 'size': 10, 'sha256': _shaB},
          }),
        ),
      });
      final res = await UpdateChecker(
        http: http,
        sources: sources,
      ).check(installed: AppVersion.tryParse('1.0.0'), flavor: ApkFlavor.x64);
      expect(res, isA<CheckFound>());
      final found = res as CheckFound;
      expect(found.release.version.name, '1.4.0');
      expect(found.release.apkFor(ApkFlavor.x64), isNotNull);
    });

    test(
      'when no source offers an APK for this device, a version-only candidate is not delivered as CheckFound',
      () async {
        final http = FakeHttp({
          epA: (_, _) => textResponse(
            manifest('1.5.0', {
              'x64': {'name': 'z.apk', 'size': 10, 'sha256': _shaA},
            }),
          ),
          epB: (_, _) => textResponse(manifest('1.4.0', {})),
        });
        final res = await UpdateChecker(
          http: http,
          sources: sources,
        ).check(installed: AppVersion.tryParse('1.0.0'), flavor: ApkFlavor.arm64);
        expect(res, isNot(isA<CheckFound>()));
      },
    );
  });
}
