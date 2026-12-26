import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';

import 'delta.dart';
import 'release.dart';
import 'update_config.dart';
import 'update_http.dart';

/// Lowercase hex SHA-256 of a file.
typedef Sha256Hasher = Future<String> Function(File file);

/// Hashes off the UI isolate (an APK is ~180 MB).
Future<String> sha256OfFile(File file) {
  final path = file.path;
  return Isolate.run(() async => (await sha256.bind(File(path).openRead()).first).toString());
}

class DownloadProgress {
  const DownloadProgress({required this.received, required this.total, required this.source});

  final int received;
  final int? total;

  /// Mirror label ("GitHub", "ghfast.top").
  final String source;
}

enum DownloadFailure {
  /// Every URL failed to connect or kept dropping.
  network,

  /// Servers answered, but not with the file (404, 5xx…).
  unavailable,

  /// The file arrived but its SHA-256 didn't match, from every source.
  checksum,

  /// Couldn't write the file (disk full).
  storage,
}

sealed class DownloadOutcome {
  const DownloadOutcome();
}

final class DownloadDone extends DownloadOutcome {
  const DownloadDone(this.file, this.from);

  final File file;

  /// Where it came from; null when an earlier download was reused.
  final DownloadUrl? from;
}

final class DownloadCancelled extends DownloadOutcome {
  const DownloadCancelled();
}

final class DownloadFailed extends DownloadOutcome {
  const DownloadFailed(this.failure);

  final DownloadFailure failure;
}

/// Cancels a running [ApkDownloader.download]; the partial file is kept so
/// the next try resumes.
class CancelToken {
  final _cancelled = Completer<void>();

  bool get isCancelled => _cancelled.isCompleted;
  Future<void> get whenCancelled => _cancelled.future;

  void cancel() {
    if (!_cancelled.isCompleted) _cancelled.complete();
  }
}

enum _Step { complete, cancelled, interrupted, oversized, tooLarge, unreachable, rejected, storage }

/// Hard absolute byte ceiling for APK downloads and delta-built target APKs
/// (`768 MiB = 768 * 1024 * 1024` bytes, user-authorized in REVIEW-FIX-001),
/// enforced on declared sizes, patch header target lengths and while streaming.
const maxApkDownloadBytes = 768 * 1024 * 1024;

/// Hard absolute byte ceiling for incremental Patch downloads
/// (`512 MiB = 512 * 1024 * 1024` bytes), never raised with the APK ceiling.
const maxPatchDownloadBytes = 512 * 1024 * 1024;

/// Backwards-compatible alias for [maxPatchDownloadBytes] (512 MiB).
const maxDownloadBytes = maxPatchDownloadBytes;

/// Overflow-safe chunk budget check (pure comparisons/subtractions only).
bool chunkFitsDownloadLimit(int received, int chunkLength, int limitBytes) =>
    limitBytes > 0 &&
    received >= 0 &&
    chunkLength >= 0 &&
    received <= limitBytes &&
    chunkLength <= limitBytes - received;

/// Downloads one file into [directory], resuming `<name>.part` with HTTP
/// ranges, falling through the URLs in order, and only hands it over once
/// its SHA-256 matches.
class ApkDownloader {
  ApkDownloader({
    required this.http,
    required this.directory,
    this.hasher = sha256OfFile,
    this.idleTimeout = const Duration(seconds: 30),
    this.connectTimeout = const Duration(seconds: 15),
    this.retriesPerUrl = 2,
    this.progressStep = 512 * 1024,
    this.maxBytes = maxApkDownloadBytes,
    this.maxPatchBytes = maxPatchDownloadBytes,
  });

  final UpdateHttp http;
  final Directory directory;
  final Sha256Hasher hasher;

  /// Absolute byte ceiling for APK downloads and delta-built APKs (defaults to
  /// [maxApkDownloadBytes], 768 MiB).
  final int maxBytes;

  /// Absolute byte ceiling for incremental Patch downloads (defaults to
  /// [maxPatchDownloadBytes], 512 MiB — never inherits [maxBytes]).
  final int maxPatchBytes;

  static int _patchSeq = 0;

  /// Serialises concurrent downloads of the same target path so two tasks
  /// never write or rename the same `.part` file concurrently.
  static final Map<String, Future<void>> _pathLocks = {};

  /// No byte for this long counts as a dropped connection.
  final Duration idleTimeout;
  final Duration connectTimeout;

  /// Extra resumes on the same URL after a drop mid-file.
  final int retriesPerUrl;

  /// Bytes between progress callbacks.
  final int progressStep;

  Future<T> _withPathLock<T>(String lockName, Future<T> Function() action) {
    final key = '${directory.path}\u0000$lockName';
    final completer = Completer<void>();
    final gate = completer.future;
    final previous = _pathLocks[key] ?? Future<void>.value();
    _pathLocks[key] = gate;
    return previous.then((_) => action()).whenComplete(() {
      completer.complete();
      if (identical(_pathLocks[key], gate)) _pathLocks.remove(key);
    });
  }

  Future<DownloadOutcome> download({
    required String fileName,
    required String sha256,
    required List<DownloadUrl> urls,
    int? expectedSize,
    void Function(DownloadProgress progress)? onProgress,
    void Function()? onVerifying,
    CancelToken? cancel,
  }) {
    return _withPathLock(
      fileName,
      () => _downloadLocked(
        fileName: fileName,
        sha256: sha256,
        urls: urls,
        expectedSize: expectedSize,
        limitBytes: maxBytes,
        onProgress: onProgress,
        onVerifying: onVerifying,
        cancel: cancel,
      ),
    );
  }

  Future<DownloadOutcome> _downloadLocked({
    required String fileName,
    required String sha256,
    required List<DownloadUrl> urls,
    int? expectedSize,
    required int limitBytes,
    void Function(DownloadProgress progress)? onProgress,
    void Function()? onVerifying,
    CancelToken? cancel,
  }) async {
    final expectedSha = normalizeSha256(sha256);
    if (!isSafePlainFileName(fileName) || expectedSha == null || limitBytes <= 0) {
      return const DownloadFailed(DownloadFailure.checksum);
    }
    final File target;
    final File part;
    try {
      await directory.create(recursive: true);
      target = File('${directory.path}/$fileName');
      part = File('${target.path}.part');
      if (expectedSize != null && (expectedSize < 0 || expectedSize > limitBytes)) {
        // Declared size exceeds the absolute cap (or is negative): refuse before
        // downloading and never leave a resumable part for it behind.
        await _deleteQuietly(part);
        return const DownloadFailed(DownloadFailure.unavailable);
      }
      if (await target.exists()) {
        if (cancel?.isCancelled ?? false) return const DownloadCancelled();
        final actualLength = await target.length();
        // Cache reuse requires ALL three: within current limitBytes (768 MiB
        // for APK / 512 MiB for Patch), matching declared expectedSize when
        // given, and exact SHA-256. Otherwise treat as invalid cache.
        final lengthOk = actualLength <= limitBytes && (expectedSize == null || actualLength == expectedSize);
        if (lengthOk) {
          onVerifying?.call();
          if (await hasher(target) == expectedSha) return DownloadDone(target, null);
        }
        // Invalid cache (oversize, size mismatch or wrong hash) must never be
        // delivered: delete before falling through to network download. A
        // failed delete throws FileSystemException and fails closed (storage).
        await target.delete();
      }
    } on FileSystemException {
      return const DownloadFailed(DownloadFailure.storage);
    }

    var failure = DownloadFailure.network;
    for (final url in urls) {
      if (!isSafeUpdateUrl(url.url)) continue;
      var attempt = 0;
      while (true) {
        if (cancel?.isCancelled ?? false) return const DownloadCancelled();
        final step = await _fetch(url, part, expectedSize, limitBytes, onProgress, cancel);
        if (step == _Step.cancelled) return const DownloadCancelled();
        if (step == _Step.storage) return const DownloadFailed(DownloadFailure.storage);
        if (step == _Step.tooLarge) {
          // Body exceeded the absolute byte ceiling: partial file already
          // removed, do not retry this URL's oversized body; try next source.
          if (failure != DownloadFailure.checksum) failure = DownloadFailure.unavailable;
          break;
        }
        if (step == _Step.complete) {
          // The UI can still cancel while the file is closing or being renamed.
          if (cancel?.isCancelled ?? false) return const DownloadCancelled();
          try {
            await part.rename(target.path);
            if (cancel?.isCancelled ?? false) return const DownloadCancelled();
            onVerifying?.call();
            if (await hasher(target) == expectedSha) return DownloadDone(target, url);
            // Corrupt or tampered: start over from the next source.
            await target.delete();
          } on FileSystemException {
            return const DownloadFailed(DownloadFailure.storage);
          }
          failure = DownloadFailure.checksum;
          break;
        }
        if (step == _Step.rejected) {
          if (failure != DownloadFailure.checksum) failure = DownloadFailure.unavailable;
          break;
        }
        if (step == _Step.unreachable || ++attempt > retriesPerUrl) break;
        // _Step.interrupted: resume on the same URL.
      }
    }
    return DownloadFailed(failure);
  }

  /// [fileName] built from [base] (the installed APK) and [patch], which is
  /// downloaded under its own [maxPatchBytes] ceiling and an independent lock,
  /// then built, verified and renamed under the exact same target path lock as
  /// [download] (ceiling [maxBytes], checked from the patch header before any
  /// output byte is created). The patch temp file is deleted afterwards.
  /// Failed when anything goes wrong: the caller downloads the whole file.
  Future<DownloadOutcome> downloadPatched({
    required ReleasePatch patch,
    required File base,
    required String fileName,
    required String sha256,
    required List<DownloadUrl> urls,
    int? expectedSize,
    void Function(DownloadProgress progress)? onProgress,
    void Function()? onVerifying,
    CancelToken? cancel,
  }) async {
    final targetSha = normalizeSha256(sha256);
    final patchLimit = maxPatchBytes;
    final apkLimit = maxBytes;
    if (!isSafePlainFileName(fileName) ||
        !isSafePlainFileName(patch.name) ||
        targetSha == null ||
        patchLimit <= 0 ||
        apkLimit <= 0) {
      return const DownloadFailed(DownloadFailure.checksum);
    }
    // A patch and an APK (or two tasks) must never write the same public part
    // name, even if a manifest gives the patch the APK's own asset name.
    var stalePatchPartBase = patch.name;
    while (stalePatchPartBase == fileName || stalePatchPartBase == '$fileName.part') {
      stalePatchPartBase = '$stalePatchPartBase.patch';
    }
    if (patch.size < 0 || patch.size > patchLimit) {
      await _deleteQuietly(File('${directory.path}/$stalePatchPartBase.part'));
      return const DownloadFailed(DownloadFailure.unavailable);
    }
    if (expectedSize != null && (expectedSize < 0 || expectedSize > apkLimit)) {
      await _deleteQuietly(File('${directory.path}/$fileName.part'));
      return const DownloadFailed(DownloadFailure.unavailable);
    }
    // Unique patch download path per invocation: a concurrent downloadPatched
    // never shares (or cleans up) another task's patch file or patch lock.
    final prefix = stalePatchPartBase.length > 170 ? stalePatchPartBase.substring(0, 170) : stalePatchPartBase;
    var patchLocal = '$prefix.p${++_patchSeq}.patch';
    while (patchLocal == fileName || patchLocal == '$fileName.part') {
      patchLocal = '$patchLocal.patch';
    }

    // Phase 1: fetch the patch under its own lock and 512 MiB default ceiling.
    // The lock is fully released before Phase 2 acquires the target lock (no
    // nested lock acquisition -> deadlock-free).
    final privatePatchPart = File('${directory.path}/$patchLocal.part');
    final got = await _withPathLock(
      patchLocal,
      () => _downloadLocked(
        fileName: patchLocal,
        sha256: patch.sha256,
        urls: urls,
        expectedSize: patch.size,
        limitBytes: patchLimit,
        onProgress: onProgress,
        onVerifying: onVerifying,
        cancel: cancel,
      ),
    );
    if (got is! DownloadDone) {
      // Unique per-invocation patch part can never be resumed by a later call.
      await _deleteQuietly(privatePatchPart);
      return got;
    }

    try {
      // Phase 2: entire target APK build, verification and rename under the
      // same target path lock used by download(fileName: ...). Lock release is
      // guaranteed by whenComplete on every success/failure/cancel path.
      return await _withPathLock(fileName, () async {
        final target = File('${directory.path}/$fileName');
        final part = File('${target.path}.part');
        try {
          if (cancel?.isCancelled ?? false) return const DownloadCancelled();
          await applyDeltaPatch(
            base: base,
            patch: got.file,
            out: part,
            baseSha256: patch.from,
            targetSha256: targetSha,
            targetSize: expectedSize,
            maxTargetBytes: apkLimit,
          );
          if (await part.length() > apkLimit) {
            throw const FormatException('built APK exceeds the size limit');
          }
          if (cancel?.isCancelled ?? false) {
            await _deleteQuietly(part);
            return const DownloadCancelled();
          }
          onVerifying?.call();
          await part.rename(target.path);
          return DownloadDone(target, got.from);
        } on Object {
          await _deleteQuietly(part);
          // Another base, a broken patch, over-limit target, or no room.
          return const DownloadFailed(DownloadFailure.checksum);
        }
      });
    } finally {
      await _deleteQuietly(got.file);
      await _deleteQuietly(privatePatchPart);
    }
  }

  Future<_Step> _fetch(
    DownloadUrl url,
    File part,
    int? expectedSize,
    int limitBytes,
    void Function(DownloadProgress progress)? onProgress,
    CancelToken? cancel,
  ) async {
    var offset = 0;
    try {
      offset = await part.exists() ? await part.length() : 0;
      if (expectedSize != null && offset > expectedSize) {
        await part.delete();
        offset = 0;
      }
    } on FileSystemException {
      return _Step.storage;
    }
    if (expectedSize != null && offset == expectedSize && offset > 0) return _Step.complete;

    // A failed cache check or prior source may have left the caller verifying.
    // Report the actual resume point before waiting for response headers.
    onProgress?.call(DownloadProgress(received: offset, total: expectedSize, source: url.label));
    if (cancel?.isCancelled ?? false) return _Step.cancelled;

    final UpdateHttpResponse response;
    try {
      response = await http.get(
        url.url,
        headers: {
          ...url.headers,
          // Ranges count raw bytes; no transparent gzip.
          'accept-encoding': 'identity',
          'range': ?(offset > 0 ? 'bytes=$offset-' : null),
        },
        timeout: connectTimeout,
      );
    } on Object {
      return (cancel?.isCancelled ?? false) ? _Step.cancelled : _Step.unreachable;
    }
    // Cancellation can arrive while get is waiting for response headers.
    if (cancel?.isCancelled ?? false) {
      final body = response.body.listen(null, onError: (Object _) {});
      unawaited(body.cancel().catchError((Object _) {}));
      return _Step.cancelled;
    }

    final sentRange = offset > 0;
    var append = false;
    int? bodyLimit; // exact/maximum byte count of this response body
    int? rangeTotal; // complete file size from a validated Content-Range
    switch (response.status) {
      case 206:
        // A 206 is only valid when we actually asked for a Range.
        final cr = response.headers['content-range'] ?? response.headers['Content-Range'];
        final m = cr == null ? null : RegExp(r'^\s*bytes\s+(\d+)-(\d+)/(\d+)\s*$', caseSensitive: false).firstMatch(cr);
        final start = m == null ? null : int.tryParse(m.group(1)!);
        final end = m == null ? null : int.tryParse(m.group(2)!);
        final totalSize = m == null ? null : int.tryParse(m.group(3)!);
        if (!sentRange ||
            start == null ||
            end == null ||
            totalSize == null ||
            start != offset ||
            end < start ||
            end - start >= limitBytes ||
            totalSize <= end) {
          await response.discard();
          await _deleteQuietly(part);
          return _Step.interrupted;
        }
        final span = end - start + 1; // safe: end - start < limitBytes
        if (response.contentLength != null && response.contentLength != span) {
          await response.discard();
          await _deleteQuietly(part);
          return _Step.interrupted;
        }
        append = true;
        final metaRemaining = expectedSize == null ? null : expectedSize - offset;
        bodyLimit = metaRemaining == null || metaRemaining < span ? metaRemaining : span;
        rangeTotal = totalSize;
      case 200:
        offset = 0;
        bodyLimit = expectedSize ?? response.contentLength;
        final cl = response.contentLength;
        if (cl != null && cl > limitBytes) {
          await response.discard();
          await _deleteQuietly(part);
          return _Step.tooLarge;
        }
      case 416:
        await response.discard();
        // Nothing past the end: either already complete or the part is junk.
        if (expectedSize != null && offset == expectedSize) return _Step.complete;
        await _deleteQuietly(part);
        return _Step.interrupted;
      default:
        await response.discard();
        return _Step.rejected;
    }

    final total =
        expectedSize ?? rangeTotal ?? (response.contentLength == null ? null : offset + response.contentLength!);
    final bodyStart = offset;
    var received = offset;
    var reported = received;
    onProgress?.call(DownloadProgress(received: received, total: total, source: url.label));

    final IOSink sink;
    try {
      sink = part.openWrite(mode: append ? FileMode.append : FileMode.write);
    } on FileSystemException {
      await response.discard();
      return _Step.storage;
    }
    final done = Completer<_Step>();
    // File writes fail asynchronously. Catch the sink's error while the
    // response is still streaming, before it escapes as an unhandled error.
    unawaited(
      sink.done.then<void>(
        (_) {},
        onError: (Object error) {
          if (!done.isCompleted) done.complete(_Step.storage);
        },
      ),
    );
    late final StreamSubscription<List<int>> sub;
    sub = response.body
        .timeout(idleTimeout)
        .listen(
          (chunk) {
            if (done.isCompleted) return;
            // Hard absolute cap first (overflow-safe subtraction), independent
            // of Content-Length and of declared metadata size.
            if (!chunkFitsDownloadLimit(received, chunk.length, limitBytes)) {
              done.complete(_Step.tooLarge);
              return;
            }
            if (bodyLimit != null) {
              final bodySoFar = received - bodyStart;
              final remaining = bodyLimit - bodySoFar;
              if (remaining < 0 || chunk.length > remaining) {
                done.complete(_Step.oversized);
                return;
              }
            }
            sink.add(chunk);
            received += chunk.length;
            if (received - reported >= progressStep) {
              reported = received;
              onProgress?.call(DownloadProgress(received: received, total: total, source: url.label));
            }
          },
          onError: (Object error) {
            if (!done.isCompleted) done.complete(_Step.interrupted);
          },
          onDone: () {
            if (!done.isCompleted) done.complete(_Step.complete);
          },
          cancelOnError: true,
        );
    unawaited(
      cancel?.whenCancelled.then((_) {
        if (done.isCompleted) return;
        done.complete(_Step.cancelled);
        unawaited(sub.cancel());
      }),
    );
    var step = await done.future;
    if (step == _Step.storage || step == _Step.oversized || step == _Step.tooLarge) {
      // Stop an unfinished response without waiting for its producer cleanup
      // before reporting this failed attempt, or leaving its error loose.
      unawaited(sub.cancel().catchError((Object _) {}));
    }
    try {
      // close waits for buffered writes too. flush can wait forever after an
      // earlier write error has already completed sink.done.
      await sink.close();
    } on FileSystemException {
      return _Step.storage;
    }
    if (step == _Step.tooLarge) {
      await _deleteQuietly(part);
      return _Step.tooLarge;
    }
    if (step == _Step.oversized) {
      await _deleteQuietly(part);
      return _Step.interrupted;
    }
    if (step == _Step.complete) {
      onProgress?.call(DownloadProgress(received: received, total: total, source: url.label));
      // Response body byte count must match Content-Range span (206) and the
      // final file length must match metadata (when declared).
      if (bodyLimit != null && received - bodyStart != bodyLimit) step = _Step.interrupted;
      if (total != null && received != total) step = _Step.interrupted;
    }
    if (step != _Step.complete && step != _Step.storage && (cancel?.isCancelled ?? false)) {
      return _Step.cancelled;
    }
    return step;
  }

  static Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // Overwritten on the next 200 anyway.
    }
  }

  /// Deletes every file in [directory] except those in [keep] (and their `.part`).
  Future<void> clean({Iterable<String> keep = const []}) async {
    try {
      if (!await directory.exists()) return;
      await for (final entity in directory.list()) {
        final name = entity.uri.pathSegments.lastWhere((s) => s.isNotEmpty, orElse: () => '');
        if (keep.any((k) => name == k || name == '$k.part')) continue;
        await entity.delete(recursive: true);
      }
    } on FileSystemException {
      // Cache dir; the system may clear it anyway.
    }
  }
}

/// The asset's SHA-256 from one checksum file (e.g. `SHA256SUMS`), tried through
/// [urls] (each a mirror of the same file). Null when no source has it or the
/// file carries conflicting entries.
Future<String?> fetchSha256FromSums(UpdateHttp http, List<DownloadUrl> urls, String assetName) async {
  if (!isSafePlainFileName(assetName)) return null;
  for (final url in urls) {
    if (!isSafeUpdateUrl(url.url)) continue;
    try {
      final response = await http.get(url.url, headers: url.headers, timeout: const Duration(seconds: 12));
      if (response.status != HttpStatus.ok) {
        await response.discard();
        continue;
      }
      final sums = parseSha256Sums(await response.text(maxBytes: 256 * 1024));
      if (sums[assetName] case final hex?) return hex;
    } on Object {
      continue;
    }
  }
  return null;
}

/// Result of cross-checking a release's checksum files for one asset.
typedef ChecksumLookup = ({String? sha256, bool conflict});

/// Resolves [assetName]'s SHA-256 from one or more checksum files of the same
/// release ([checksumFiles] is one mirror-candidate list per checksum file, so
/// `SHA256SUMS` and `SHA256SUMS.txt` are separate inner lists).
///
/// Each checksum file is read from its first reachable mirror; conflicting
/// duplicate entries inside a fetched 200 file, or the same file name carrying
/// different hashes across two fetched files, set `conflict` (never "last wins").
Future<ChecksumLookup> fetchReleaseSha256(
  UpdateHttp http,
  List<List<DownloadUrl>> checksumFiles,
  String assetName,
) async {
  if (!isSafePlainFileName(assetName)) return (sha256: null, conflict: true);
  String? found;
  for (final group in checksumFiles) {
    for (final url in group) {
      if (!isSafeUpdateUrl(url.url)) continue;
      try {
        final response = await http.get(url.url, headers: url.headers, timeout: const Duration(seconds: 12));
        if (response.status != HttpStatus.ok) {
          await response.discard();
          continue;
        }
        final body = await response.text(maxBytes: 256 * 1024);
        final Map<String, String> sums;
        try {
          sums = parseSha256Sums(body);
        } on FormatException {
          return (sha256: null, conflict: true);
        }
        final value = sums[assetName];
        if (value != null) {
          if (found != null && found != value) return (sha256: null, conflict: true);
          found = value;
        }
        break; // file fetched from a mirror; move to the next checksum file
      } on Object {
        continue;
      }
    }
  }
  return (sha256: found, conflict: false);
}
