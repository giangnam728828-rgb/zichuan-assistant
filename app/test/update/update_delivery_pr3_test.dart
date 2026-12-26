// ZA-P0-PR3: controller-level source fallback, SHA-256 resolution rules, and
// final install / system-install / export integrity re-verification.

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dsh_app/state/artifacts.dart' show FilesChannel, filesChannelProvider;
import 'package:dsh_app/state/update_state.dart';
import 'package:dsh_app/update/installer.dart';
import 'package:dsh_app/update/release.dart';
import 'package:dsh_app/update/update_config.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

const _apkName = 'dsh-go-1.2.0-arm64.apk';
const _assetUrl = 'https://github.com/$updateRepo/releases/download/v1.2.0/$_apkName';
const _sumsUrl = 'https://github.com/$updateRepo/releases/download/v1.2.0/SHA256SUMS';
const _sumsTxtUrl = 'https://github.com/$updateRepo/releases/download/v1.2.0/SHA256SUMS.txt';
const _manifestUrl = 'https://github.com/$updateRepo/releases/latest/download/update.json';
const _feedUrl = 'https://feed.example.com/update.json';

final _apkBytes = utf8.encode('PK pr3 verified apk payload bytes');
final _sha = sha256.convert(_apkBytes).toString();

class _ExportCall {
  _ExportCall(this.path, this.name, this.sha256);
  final String path;
  final String name;
  final String sha256;
}

class _RecordingFiles extends FilesChannel {
  final saved = <_ExportCall>[];

  @override
  Future<String> saveToDownloads(String hostPath, {required String name, required String mime}) async {
    final bytes = await File(hostPath).readAsBytes();
    saved.add(_ExportCall(hostPath, name, sha256.convert(bytes).toString()));
    return 'Download/知川助手/$name';
  }
}

class _TamperOnInspectInstaller extends FakeInstaller {
  @override
  Future<ApkInspection> inspect(String path) async {
    // Tamper with the exact file after pre-inspect hash check passed.
    File(path).writeAsBytesSync(utf8.encode('tampered inside inspect window'));
    return super.inspect(path);
  }
}

Map<String, Object?> _manifest({
  String? sha,
  String version = '1.2.0+2',
  String tag = 'v1.2.0',
  Map<String, Object?>? assets,
}) => {
  'schema': 1,
  'version': version,
  'tag': tag,
  'assets':
      assets ??
      {
        'arm64': {'name': _apkName, 'url': _assetUrl, 'size': _apkBytes.length, 'sha256': ?sha},
      },
};

class _Rig {
  _Rig(this.c, this.http, this.installer, this.dir, this.files);
  final ProviderContainer c;
  final FakeHttp http;
  final FakeInstaller installer;
  final Directory dir;
  final _RecordingFiles files;
  AppUpdateController get controller => c.read(appUpdateProvider.notifier);
  AppUpdateState get state => c.read(appUpdateProvider);
  File get apkFile => File('${dir.path}/$_apkName');
}

Future<_Rig> _rig(
  Map<String, Route> routes, {
  UpdateSources sources = const UpdateSources(mirrors: [UpdateMirror.github], useGithubApi: false),
  FakeInstaller? installer,
  String flavor = 'arm64',
}) async {
  SharedPreferences.setMockInitialValues({});
  final dir = await Directory.systemTemp.createTemp('pr3_delivery_');
  final http = FakeHttp(routes);
  final fakeInstaller = installer ?? FakeInstaller();
  final files = _RecordingFiles();
  final c = ProviderContainer(
    overrides: [
      updateHttpProvider.overrideWithValue(http),
      updateInstallerProvider.overrideWithValue(fakeInstaller),
      updateSourcesProvider.overrideWithValue(sources),
      updateFlavorNameProvider.overrideWithValue(flavor),
      updateDirectoryProvider.overrideWithValue(() async => dir),
      filesChannelProvider.overrideWithValue(files),
    ],
  );
  addTearDown(c.dispose);
  addTearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });
  final rig = _Rig(c, http, fakeInstaller, dir, files);
  await rig.controller.ready;
  return rig;
}

Future<_Rig> _downloadedRig({FakeInstaller? installer}) async {
  final r = await _rig({
    _manifestUrl: (_, _) => textResponse(jsonEncode(_manifest(sha: _sha))),
    _assetUrl: fileRoute(_apkBytes),
  }, installer: installer);
  await r.controller.check();
  await r.controller.startDownload();
  expect(r.state.task, UpdateTaskPhase.ready, reason: 'precondition: verified APK ready');
  return r;
}

void main() {
  group('B & defaults: controller fallback and default source config', () {
    test('defaultUpdateSources keeps automatic GitHub API check off and channel/feed off by default', () {
      final s = defaultUpdateSources();
      expect(s.useGithubApi, isFalse);
      expect(s.channel, isNull);
      expect(s.feed, isNull);
    });

    test('controller skips newer feed A lacking arm64 APK and offers arm64 APK from later mirror B', () async {
      final m2Manifest = 'https://m2.example/https://github.com/$updateRepo/releases/latest/download/update.json';
      final sources = UpdateSources(
        feed: Uri.parse(_feedUrl),
        mirrors: const [UpdateMirror(id: 'm2', label: 'm2', prefix: 'https://m2.example/')],
        useGithubApi: false,
      );
      final r = await _rig({
        _feedUrl: (_, _) => textResponse(
          jsonEncode(
            _manifest(
              version: '2.0.0',
              tag: 'v2.0.0',
              assets: {
                'x64': {'name': 'dsh-go-2.0.0-x64.apk', 'size': 10, 'sha256': _sha},
              },
            ),
          ),
        ),
        m2Manifest: (_, _) => textResponse(jsonEncode(_manifest())),
      }, sources: sources);
      final phase = await r.controller.check();
      expect(phase, UpdateCheckPhase.available);
      expect(r.state.latest!.version.name, '1.2.0');
      expect(r.state.asset?.name, _apkName);
      expect(r.http.urls, [_feedUrl, m2Manifest]);
    });
  });

  group('H: SHA-256 from asset digest or consistent checksum files', () {
    test('asset digest preferred: no SHA256SUMS request made when manifest provides sha256', () async {
      final r = await _rig({
        _manifestUrl: (_, _) => textResponse(jsonEncode(_manifest(sha: _sha))),
        _assetUrl: fileRoute(_apkBytes),
      });
      await r.controller.check();
      await r.controller.startDownload();
      expect(r.state.task, UpdateTaskPhase.ready);
      expect(r.http.urls, isNot(contains(_sumsUrl)));
      expect(r.http.urls, isNot(contains(_sumsTxtUrl)));
    });

    test('both SHA256SUMS and SHA256SUMS.txt with same hash agree and pin digest', () async {
      final r = await _rig({
        _manifestUrl: (_, _) => textResponse(jsonEncode(_manifest())),
        _sumsUrl: (_, _) => textResponse('$_sha  $_apkName\n'),
        _sumsTxtUrl: (_, _) => textResponse('$_sha  $_apkName\n'),
        _assetUrl: fileRoute(_apkBytes),
      });
      await r.controller.check();
      await r.controller.startDownload();
      expect(r.state.task, UpdateTaskPhase.ready);
      expect(r.state.asset!.sha256, _sha);
      expect(r.http.urls, containsAll([_sumsUrl, _sumsTxtUrl, _assetUrl]));
    });

    test('conflicting SHA256SUMS vs SHA256SUMS.txt refuses candidate and never downloads APK', () async {
      final r = await _rig({
        _manifestUrl: (_, _) => textResponse(jsonEncode(_manifest())),
        _sumsUrl: (_, _) => textResponse('$_sha  $_apkName\n'),
        _sumsTxtUrl: (_, _) => textResponse('${'0' * 64}  $_apkName\n'),
        _assetUrl: fileRoute(_apkBytes),
      });
      await r.controller.check();
      await r.controller.startDownload();
      expect(r.state.task, UpdateTaskPhase.failed);
      expect(r.state.problem, UpdateProblem.checksum);
      expect(r.http.urls, isNot(contains(_assetUrl)), reason: 'ambiguous integrity metadata: nothing downloaded');
      expect(r.state.apkHere, isFalse);
    });

    test('SHA256SUMS.txt alone resolves digest when SHA256SUMS is unavailable', () async {
      final r = await _rig({
        _manifestUrl: (_, _) => textResponse(jsonEncode(_manifest())),
        _sumsTxtUrl: (_, _) => textResponse('$_sha *$_apkName\n'),
        _assetUrl: fileRoute(_apkBytes),
      });
      await r.controller.check();
      await r.controller.startDownload();
      expect(r.state.task, UpdateTaskPhase.ready);
      expect(r.state.asset!.sha256, _sha);
    });

    test('no asset digest and no checksum file -> not verified and never delivered to installer', () async {
      final r = await _rig({_manifestUrl: (_, _) => textResponse(jsonEncode(_manifest()))});
      await r.controller.check();
      await r.controller.startDownload();
      expect(r.state.task, UpdateTaskPhase.failed);
      expect(r.state.problem, UpdateProblem.noChecksum);
      expect(r.state.apkHere, isFalse);
      await r.controller.install();
      expect(r.installer.calls, isNot(contains('install')));
      expect(r.installer.calls, isNot(contains('openWithSystemInstaller')));
    });
  });

  group('H: final delivery re-hashing against actual file', () {
    test('tampered APK on disk before install is forbidden, discarded and reported as checksum', () async {
      final r = await _downloadedRig();
      r.apkFile.writeAsBytesSync(utf8.encode('evil replaced apk bytes'));
      await r.controller.install();
      expect(r.installer.calls, isNot(contains('install')));
      expect(r.installer.calls, isNot(contains('openWithSystemInstaller')));
      expect(r.state.problem, UpdateProblem.checksum);
      expect(r.state.task, UpdateTaskPhase.failed);
      expect(r.apkFile.existsSync(), isFalse, reason: 'tampered file discarded');
    });

    test('tamper during inspect (after first hash) is caught by final pre-install hash', () async {
      final r = await _downloadedRig(installer: _TamperOnInspectInstaller());
      await r.controller.install();
      expect(r.installer.calls, contains('inspect'));
      expect(r.installer.calls, isNot(contains('install')));
      expect(r.state.problem, UpdateProblem.checksum);
    });

    test('tampered APK before installWithSystem is not opened in system installer', () async {
      final r = await _downloadedRig();
      r.apkFile.writeAsBytesSync(utf8.encode('tampered before system installer'));
      expect(await r.controller.installWithSystem(), isFalse);
      expect(r.installer.calls, isNot(contains('openWithSystemInstaller')));
      expect(r.state.problem, UpdateProblem.checksum);
    });

    test('untampered APK exports the exact verified file to downloads', () async {
      final r = await _downloadedRig();
      final where = await r.controller.exportApk();
      expect(where, 'Download/知川助手/$_apkName');
      expect(r.files.saved, hasLength(1));
      expect(r.files.saved.single.path, r.apkFile.path);
      expect(r.files.saved.single.sha256, _sha);
    });

    test('tampered APK before export is forbidden and never passed to saveToDownloads', () async {
      final r = await _downloadedRig();
      r.apkFile.writeAsBytesSync(utf8.encode('tampered before export'));
      expect(await r.controller.exportApk(), isNull);
      expect(r.files.saved, isEmpty, reason: 'export entry refused to deliver tampered bytes');
      expect(r.state.problem, UpdateProblem.checksum);
    });
  });

  group('C/H regression sanity: legacy defaults and cached manifest untouched', () {
    test('toManifestJson round-trip and flavor parsing still work', () {
      final info = parseUpdateManifest(_manifest(sha: _sha));
      final again = parseUpdateManifest(jsonDecode(jsonEncode(info.toManifestJson())));
      expect(again.apkFor(ApkFlavor.arm64)!.sha256, _sha);
    });
  });
}
