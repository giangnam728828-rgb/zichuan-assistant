/// Turn pause/resume is an optional dsh-go Host capability (V5.0.5 · P0 · 4;
/// docs/v5.0.5-turn-pause-contract.md). A stock Host without the bridge route
/// must never be shown a pause key, and pausing never falls back to cancel.
library;

import 'dart:convert';

import 'carrier.dart';
import 'errors.dart';
import 'json.dart';
import 'session_api.dart';

const turnControlCapabilityPath = '/dsh-go/v1/turns';
const turnPausePath = '/dsh-go/v1/turns/pause';
const turnResumePath = '/dsh-go/v1/turns/resume';
const _maxReplyBytes = 8192;
final _sessionRule = RegExp(r'^\S{1,256}$');

/// Host-side pause-point errors the UI maps to states. `turn-pause-expired`
/// (the bridge restarted, or the point aged out) is the "resume is no longer
/// possible" answer; the others are misuse that should stay invisible.
const turnControlErrorCodes = {
  'session-not-found',
  'turn-not-running',
  'turn-not-paused',
  'turn-pause-expired',
  'unavailable',
};

extension TurnControlApi on DshClient {
  /// A fresh capability read, never inferred from version strings: a missing
  /// route, a login page or another plugin's JSON is *not* proof of support.
  Future<bool> supportsTurnControl({Duration timeout = const Duration(seconds: 8)}) async {
    final transport = carrier;
    if (transport is! DshHttpCarrier) return false;
    final response = await transport.connection.get(turnControlCapabilityPath, timeout: timeout);
    if (response.statusCode == 404 || response.statusCode == 405 || response.statusCode == 501) return false;
    if (response.statusCode != 200) {
      throw DshHttpException(response.statusCode, 'turn control capability is unavailable');
    }
    final body = asMap(tryDecodeJson(response.text));
    return response.contentType == 'application/json'
        && body?['supported'] == true
        && body?['pause'] == true
        && body?['resume'] == true;
  }

  /// Pauses the running turn of [sessionId]: the Host aborts the live attempt
  /// with a `paused-by-user` hook cause, which commits the visible prefix as
  /// an interrupted assistant message and keeps the pending inbox. Resolves to
  /// the turn number the pause point belongs to.
  ///
  /// [DshRemoteException] carries the Host's error code (`turn-not-running`,
  /// `session-not-found`, `unavailable`); no retry happens here — a lost
  /// response leaves the turn running, and the next turn-end event reconciles.
  Future<int> pauseTurn(String sessionId, {Duration timeout = const Duration(seconds: 15)}) async {
    final reply = await _turnControl(turnPausePath, sessionId, timeout);
    final turn = asInt(reply['turn']);
    if (reply['paused'] != true || turn == null || turn <= 0) {
      throw const DshProtocolException('turn pause reply did not confirm the paused turn');
    }
    return turn;
  }

  /// Resumes from the pause point of [sessionId]: the Host wakes the same
  /// agent with a synthetic note naming the paused turn, so the model
  /// continues instead of rewriting. Resolves to the continuation turn number.
  Future<int> resumeTurn(String sessionId, {Duration timeout = const Duration(seconds: 15)}) async {
    final reply = await _turnControl(turnResumePath, sessionId, timeout);
    final turn = asInt(reply['turn']);
    if (reply['resumed'] != true || turn == null || turn <= 0) {
      throw const DshProtocolException('turn resume reply did not confirm the continuation turn');
    }
    return turn;
  }

  Future<Map<String, Object?>> _turnControl(String path, String sessionId, Duration timeout) async {
    if (!_sessionRule.hasMatch(sessionId)) {
      throw ArgumentError.value(sessionId, 'sessionId');
    }
    final transport = carrier;
    if (transport is! DshHttpCarrier) {
      throw const DshRemoteException('unavailable', 'this carrier cannot control turns');
    }
    final response = await transport.connection.postBytes(
      path,
      utf8.encode(jsonEncode({'sessionId': sessionId})),
      contentType: 'application/json',
      followRedirects: false,
      maxResponseBytes: _maxReplyBytes,
      timeout: timeout,
    );
    final body = response.contentType == 'application/json' ? asMap(tryDecodeJson(response.text)) : null;
    if (response.statusCode != 200) {
      final error = asMap(body?['error']);
      final code = asString(error?['code']);
      if (code != null && turnControlErrorCodes.contains(code) && code.length <= 80) {
        throw DshRemoteException(code, asString(error?['message']) ?? 'Host refused the turn control request');
      }
      if (response.statusCode == 404 || response.statusCode == 405 || response.statusCode == 501) {
        throw const DshRemoteException('unavailable', 'turn control is not supported');
      }
      throw DshHttpException(response.statusCode, 'turn control request failed');
    }
    return body ?? const {};
  }
}
