// ZA-P0-PR3: URL policy and redirect safety over real loopback sockets (HTTP and
// self-signed HTTPS inside HttpOverrides), including cross-Origin token stripping.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/update/update_config.dart';
import 'package:dsh_app/update/update_http.dart';
import 'package:flutter_test/flutter_test.dart';

const _certPem = r'''
-----BEGIN CERTIFICATE-----
MIIDJTCCAg2gAwIBAgIUCfkf6CtEr6W56ELzGdl0sd+OZ+EwDQYJKoZIhvcNAQEL
BQAwFDESMBAGA1UEAwwJbG9jYWxob3N0MB4XDTI2MTIyNTIyMTEzMVoXDTM2MTIy
MjIyMTEzMVowFDESMBAGA1UEAwwJbG9jYWxob3N0MIIBIjANBgkqhkiG9w0BAQEF
AAOCAQ8AMIIBCgKCAQEAv/6lBf9JkLn+QbqL5L5KkfyoFJFK0IFY2mGZYbr76S8y
x1pyFF1f/cD2ZrHkqK5CzEMUQQ9GSR/zvYLNfFn3xlBx9LR1lqbiamXmixRgBqY2
xQM3dzZaCLYjkd6nqFm4V1jK4S7GolwOHC1OXpF3nlj+xK4BKlA1PC3Fx7P5yZUn
4kPJytv1t2H7Hvi6McmDYnjChsaGVisIjkYp9TwAD18olmqiK9kHv9YX5dS/CSzA
gT1LjZvJbWdWDM7awBnbRj4gBBpzTJVpMoE02AJPWk/VwE69mzh4VBgoCCnGE7St
IzBsdCdCxqgKtITm9Q6ern/jHxgdW0nHk2nMKKIcYwIDAQABo28wbTAdBgNVHQ4E
FgQUfBD6WrO2FlJfgIOnranwBWhO+cAwHwYDVR0jBBgwFoAUfBD6WrO2FlJfgIOn
ranwBWhO+cAwDwYDVR0TAQH/BAUwAwEB/zAaBgNVHREEEzARgglsb2NhbGhvc3SH
BH8AAAEwDQYJKoZIhvcNAQELBQADggEBALTEv+gn72S+FWD99QsI21TV5Z376Cx+
JEOHUTQ2dPEKt+M5Cwckws3FmQFBtfckOBGZZ3s75E71zpjusgBvG0xKNMrm/8sH
UrLflCIgMLhjkMxbfHw69GglOly2gndpust/a1ApnM5D+mOrvOankAUnri7Gjmdd
KThtI6QVVpsBBbn4wd0jD8/W2/qaDl+gXdiwcD38UjUmqavCZtjW83tRMvJkutzR
C8WG6dRl0l3BXYQOGKgW4QQURHxm4We/Dqihaw9pk/2lt0SdKrzfMQCUKazIiBrz
E8wzENULcs7pcxfqmKBYldIFXXJmXrOyTFExVHfU1oR4vnBkYwJLFSw=
-----END CERTIFICATE-----
''';

const _keyPem = r'''
-----BEGIN PRIVATE KEY-----
MIIEvQIBADANBgkqhkiG9w0BAQEFAASCBKcwggSjAgEAAoIBAQC//qUF/0mQuf5B
uovkvkqR/KgUkUrQgVjaYZlhuvvpLzLHWnIUXV/9wPZmseSorkLMQxRBD0ZJH/O9
gs18WffGUHH0tHWWpuJqZeaLFGAGpjbFAzd3NloItiOR3qeoWbhXWMrhLsaiXA4c
LU5ekXeeWP7ErgEqUDU8LcXHs/nJlSfiQ8nK2/W3Yfse+LoxyYNieMKGxoZWKwiO
Rin1PAAPXyiWaqIr2Qe/1hfl1L8JLMCBPUuNm8ltZ1YMztrAGdtGPiAEGnNMlWky
gTTYAk9aT9XATr2bOHhUGCgIKcYTtK0jMGx0J0LGqAq0hOb1Dp6uf+MfGB1bSceT
acwoohxjAgMBAAECggEAUrCX3ode5chVa3Wuvqv+bfXFZmZVNIwg+p1CdEcWLA45
7oZTz9WPfDjZZs2DT+sNte/GD2dGvEPYtGxbmA0fm/gVvHDknCfwKCcPLiNuYC7C
NAP4pY1xJYNcunyM9QL/VA9YAbglsNO4+AXDVRON01M9FvRiaBj3dJ26KxKmqFym
p/AopfeICEwok5/qrqqihMvw0K6X79UwiexbQRPBomvG36GrTTabDmJsXUNAZQ+9
TIi9DpaYzeFDHBQMwf1XgjWcORBIo8JVqpHnNvYK1YoGmzxFjdyJumuukflPNHxj
Oqhky4eiHqSl3Ivy7T4I5dsLqvmN+i8Q0Wt+jcDdsQKBgQD8XC1+4C8Q0UeitZGc
wN4vS/Y140eP1HXkEYVwvnEpKkfhZT2cGWDp5Vw1sQUpK/sWwfEip8Q6DcyoG9M6
N9lWiRYi8AJBxnYJ/b3A3JlKHOuEXBFaSEWIVj3G2mp1hpoxABS24RV1vL9nF8KK
1RZnKyrGjLgRd/UDeIdHvaBBpwKBgQDCw5JqIiAmulljwDHkOXSYkadNmVM92D1w
GZhjnqq+mtDZfa66u0rklCL4rwl4lZjRalnN4YKHTBFNMTjJBNBQNidCVAfs2R6B
pPolH2fFTXSbD92th9xJArhAJnAyzfkqZFcxaYbSHX4C/wDfaAdAyH+Gjz5/i+0u
eDDJ4VXO5QKBgQDjgBG/pEipx5Dl3PuFLdXfG4K9N8SGpEkXLrh2WCjZrHUae9Nb
ywE0OoGzIX9+i1iTPoms7UMX9uK91j/I5xo2SeU739SZCVnWTfpnSDekuYeUTg+S
rT6J1v1gK/z3MD4G2ITUDPv0pRCD1saZs9m7bg3k6mzxyouF8n06LnevVwKBgEJS
cNBdcI9fk8MJFrQ98Htn1g3xsUv1D+7VeHQr+r7PX2FAkDicQMOXwlTm3hXG83QU
gCJAsb864wVjRpAFaJ534mSO0ugPg3joYho0GJUybAvFmlpWUmg2WeHWdQyH4VpT
MvHrmnKAgoGornZlKVshK3P54XFzh7/0Q8DrT9oVAoGARntV/6v0lfck7mLhj9hU
7Cvs0wmJHbCLQZB9a3bGAwNRr9H3vOTHSCGHc+EULw/ICMgXfEIUst/3niqb0APb
VwYzL11Im/HWxCakicop5Btw1W0l3TC5jZPKHEcTTzNRhCEMYltGZg6PRIBhNDyd
cCgRLuNm7Qom2lDhXgLEqFM=
-----END PRIVATE KEY-----
''';

SecurityContext _serverContext() => SecurityContext()
  ..useCertificateChainBytes(utf8.encode(_certPem))
  ..usePrivateKeyBytes(utf8.encode(_keyPem));

class _TrustCertsOverrides extends HttpOverrides {
  int created = 0;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    created++;
    final client = super.createHttpClient(context);
    client.badCertificateCallback = (cert, host, port) => true;
    return client;
  }
}

Future<void> _redirect(HttpRequest req, String location) async {
  req.response
    ..statusCode = HttpStatus.found
    ..headers.set(HttpHeaders.locationHeader, location)
    ..contentLength = 0;
  await req.response.close();
}

Future<void> _closeServer(HttpServer server) async => server.close(force: true);

void main() {
  group('D: URL policy', () {
    test('only HTTPS and loopback HTTP allowed; userinfo, empty host, bad scheme refused', () {
      expect(isSafeUpdateUrl(Uri.parse('https://github.com/a/b.apk')), isTrue);
      expect(isSafeUpdateUrl(Uri.parse('https://objects.githubusercontent.com/x?sig=1')), isTrue);
      expect(isSafeUpdateUrl(Uri.parse('http://127.0.0.1:1234/x')), isTrue);
      expect(isSafeUpdateUrl(Uri.parse('http://localhost:1234/x')), isTrue);
      for (final bad in [
        'http://dl.example.com/x.apk',
        'https://u:p@dl.example.com/x.apk',
        'http://u:p@127.0.0.1:1234/x.apk',
        'https:///no-host',
        'https://:443/no-host',
        'ftp://example.com/a',
        'file:///etc/passwd',
        'content://media/1',
        '',
      ]) {
        expect(isSafeUpdateUrl(Uri.tryParse(bad)), isFalse, reason: bad);
      }
    });

    test('IoUpdateHttp refuses non-HTTPS remote URL before creating any HttpClient', () async {
      final overrides = _TrustCertsOverrides();
      await HttpOverrides.runWithHttpOverrides(() async {
        await expectLater(
          IoUpdateHttp().get(Uri.parse('http://nonloopback.example/x.apk')),
          throwsA(isA<HttpException>()),
        );
        await expectLater(
          IoUpdateHttp().get(Uri.parse('https://user:pw@127.0.0.1/x.apk')),
          throwsA(isA<HttpException>()),
        );
      }, overrides);
      expect(overrides.created, 0, reason: 'URL policy checked before opening an HTTP client');
    });

    test('UpdateChannel rejects origin with embedded userinfo credentials', () {
      expect(UpdateChannel.tryCreate(token: 'tok', origin: 'https://user:pw@beta.example.com'), isNull);
    });
  });

  group('D: redirects (loopback HTTP and self-signed HTTPS)', () {
    test('cross-Origin HTTP redirect drops beta authorization header, keeps non-sensitive headers', () async {
      String? targetAuth;
      String? targetCustom;
      final target = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final originSub = origin.listen((req) {
        unawaited(_redirect(req, 'http://127.0.0.1:${target.port}/cdn/asset.apk'));
      });
      final targetSub = target.listen((req) async {
        targetAuth = req.headers.value(HttpHeaders.authorizationHeader);
        targetCustom = req.headers.value('x-trace-test');
        req.response
          ..statusCode = HttpStatus.ok
          ..write('cdn payload');
        await req.response.close();
      });
      try {
        final channel = UpdateChannel.tryCreate(
          token: 'beta_secret_token_123',
          origin: 'http://127.0.0.1:${origin.port}',
        )!;
        final res = await IoUpdateHttp().get(
          Uri.parse('http://127.0.0.1:${origin.port}/beta/1.2.0/a.apk'),
          headers: {...channel.headers, 'x-trace-test': 'keep-me'},
        );
        expect(res.status, HttpStatus.ok);
        expect(await res.text(), 'cdn payload');
        expect(targetAuth, isNull, reason: 'authorization must never cross Origin');
        expect(targetCustom, 'keep-me');
      } finally {
        await originSub.cancel();
        await targetSub.cancel();
        await _closeServer(origin);
        await _closeServer(target);
      }
    });

    test('HTTPS cross-Origin CDN redirect works and strips sensitive headers', () async {
      final ctx = _serverContext();
      String? seenAuth;
      final cdn = await HttpServer.bindSecure(InternetAddress.loopbackIPv4, 0, ctx);
      final start = await HttpServer.bindSecure(InternetAddress.loopbackIPv4, 0, ctx);
      final startSub = start.listen((req) {
        unawaited(_redirect(req, 'https://127.0.0.1:${cdn.port}/objects/apk'));
      });
      final cdnSub = cdn.listen((req) async {
        seenAuth = req.headers.value(HttpHeaders.authorizationHeader);
        req.response
          ..statusCode = HttpStatus.ok
          ..write('secure apk bytes');
        await req.response.close();
      });
      try {
        await HttpOverrides.runWithHttpOverrides(() async {
          final res = await IoUpdateHttp().get(
            Uri.parse('https://127.0.0.1:${start.port}/release.apk'),
            headers: const {'authorization': 'Bearer beta_secret', 'accept-encoding': 'identity'},
          );
          expect(res.status, HttpStatus.ok);
          expect(await res.text(), 'secure apk bytes');
        }, _TrustCertsOverrides());
        expect(seenAuth, isNull);
      } finally {
        await startSub.cancel();
        await cdnSub.cancel();
        await _closeServer(start);
        await _closeServer(cdn);
      }
    });

    test('HTTPS to HTTP downgrade redirect is refused and HTTP target is never contacted', () async {
      final plain = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var plainHits = 0;
      final plainSub = plain.listen((req) {
        plainHits++;
        unawaited(req.response.close());
      });
      final secure = await HttpServer.bindSecure(InternetAddress.loopbackIPv4, 0, _serverContext());
      final secureSub = secure.listen((req) {
        unawaited(_redirect(req, 'http://127.0.0.1:${plain.port}/downgrade.apk'));
      });
      try {
        await HttpOverrides.runWithHttpOverrides(() async {
          await expectLater(
            IoUpdateHttp().get(Uri.parse('https://127.0.0.1:${secure.port}/a.apk')),
            throwsA(isA<HttpException>()),
          );
        }, _TrustCertsOverrides());
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(plainHits, 0);
      } finally {
        await secureSub.cancel();
        await plainSub.cancel();
        await _closeServer(secure);
        await _closeServer(plain);
      }
    });

    test('at most 5 redirect hops are followed; 6 hops fails closed', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final sub = server.listen((req) async {
        // Path /5/<hopsRemaining>
        final parts = req.uri.pathSegments;
        final hopsLeft = int.parse(parts[1]);
        final label = parts[0];
        if (hopsLeft <= 0) {
          req.response
            ..statusCode = HttpStatus.ok
            ..write('reached-$label');
          await req.response.close();
          return;
        }
        await _redirect(req, '/$label/${hopsLeft - 1}');
      });
      try {
        final five = await IoUpdateHttp().get(Uri.parse('http://127.0.0.1:${server.port}/five/5'));
        expect(five.status, HttpStatus.ok);
        expect(await five.text(), 'reached-five');

        await expectLater(
          IoUpdateHttp().get(Uri.parse('http://127.0.0.1:${server.port}/six/6')),
          throwsA(isA<HttpException>()),
        );
      } finally {
        await sub.cancel();
        await _closeServer(server);
      }
    });

    test('redirect to non-HTTPS remote URL or URL with userinfo is refused without contacting it', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final sub = server.listen((req) {
        final target = switch (req.uri.path) {
          '/to-http' => 'http://nonloopback.invalid/steal.apk',
          '/to-userinfo' => 'http://u:p@127.0.0.1:${server.port}/cred.apk',
          _ => 'file:///etc/passwd',
        };
        unawaited(_redirect(req, target));
      });
      try {
        for (final path in ['/to-http', '/to-userinfo', '/to-file']) {
          await expectLater(
            IoUpdateHttp().get(Uri.parse('http://127.0.0.1:${server.port}$path')),
            throwsA(isA<HttpException>()),
            reason: path,
          );
        }
      } finally {
        await sub.cancel();
        await _closeServer(server);
      }
    });

    test('relative same-origin redirects resolve normally', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final sub = server.listen((req) async {
        if (req.uri.path == '/dir/start') {
          await _redirect(req, 'final.apk');
          return;
        }
        expect(req.uri.path, '/dir/final.apk');
        req.response.write('relative ok');
        await req.response.close();
      });
      try {
        final res = await IoUpdateHttp().get(Uri.parse('http://127.0.0.1:${server.port}/dir/start'));
        expect(await res.text(), 'relative ok');
      } finally {
        await sub.cancel();
        await _closeServer(server);
      }
    });
  });
}
