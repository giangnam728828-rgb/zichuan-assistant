// V5.0.5 · P0 · 4: the real pause/resume path — capability probe, pause,
// hook-confirmed pause point, resume, expiry — over a real loopback HTTP host
// and the real ChatController (docs/v5.0.5-turn-pause-contract.md).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/session_sync_host.dart';

final _time = 1792700000000;

Map<String, Object?> _event(String type, int seq, Map<String, Object?> data) => {
  'type': 'event',
  'event': {'type': type, 'seq': seq, 'time': _time + seq, 'data': data},
};

Map<String, Object?> _pausedEnd(int seq, int turn) => _event('turn/end', seq, {
  'turn': turn,
  'reason': {'kind': 'aborted', 'reason': {'kind': 'hook', 'reason': 'paused-by-user'}},
});

void main() {
  late SyncHarness h;
  final bodies = <Map<String, Object?>>[];

  Future<void> route(String path, Object? Function(Map<String, Object?> body) reply) async {
    h.host.httpRoutes[path] = (request) async {
      // A capability GET has no body; only POST carries {sessionId}.
      final raw = request.method == 'POST' ? await utf8.decoder.bind(request).first : '';
      final body = raw.isEmpty ? <String, Object?>{} : jsonDecode(raw) as Map<String, Object?>;
      bodies.add({'path': request.uri.path, ...body});
      final response = request.response;
      final value = reply(body);
      if (value is int) {
        response.statusCode = value;
      } else {
        response.statusCode = 200;
        response.headers.contentType = ContentType.json;
        response.write(jsonEncode(value));
      }
      await response.close();
    };
  }

  void push(Map<String, Object?> frame) {
    // The controller's own watch is the first follow the host accepted; the
    // later ones are resync copies and replay on their own.
    final follow = h.follows.first;
    follow.socket.item(follow.id, frame);
  }

  tearDown(() async {
    h.container.dispose();
    await h.client.close();
    await h.host.close();
  });

  test('a host without the bridge route never shows pause, and pauseTurn refuses', () async {
    h = await SyncHarness.start();
    await waitSync(() => h.state.controlReady && h.follows.isNotEmpty, 'first sync');
    // No /dsh-go/v1/turns route: the probe answers 404 -> false, every time.
    expect(h.state.canPause, isFalse);
    expect(await h.chat.pauseTurn(), isFalse);
    expect(bodies, isEmpty);
  });

  test('pause is confirmed by the hook turn/end, not by the HTTP reply', () async {
    h = await SyncHarness.start();
    await waitSync(() => h.state.controlReady && h.follows.isNotEmpty, 'synced');
    await route('/dsh-go/v1/turns', (_) => {'supported': true, 'version': 1, 'pause': true, 'resume': true});
    await route('/dsh-go/v1/turns/pause', (body) {
      expect(body['sessionId'], 'S');
      return {'paused': true, 'sessionId': 'S', 'turn': 1};
    });
    // pauseTurn probes on every call (a failed probe is not cached), so the
    // request going out is proven together with the capability being fresh.
    expect(await h.chat.pauseTurn(), isTrue);
    expect(h.state.canPause, isTrue);
    expect(h.state.paused, isFalse, reason: 'the reply alone is not a pause point');
    push(_pausedEnd(1, 1));
    await waitSync(() => h.state.paused, 'hook turn/end');
    expect(h.state.paused, isTrue);
  });

  test('resume wakes the same session and clears the pause state', () async {
    h = await SyncHarness.start();
    await waitSync(() => h.state.controlReady && h.follows.isNotEmpty, 'synced');
    await route('/dsh-go/v1/turns', (_) => {'supported': true, 'version': 1, 'pause': true, 'resume': true});
    await route('/dsh-go/v1/turns/pause', (_) => {'paused': true, 'sessionId': 'S', 'turn': 1});
    expect(await h.chat.pauseTurn(), isTrue);
    push(_pausedEnd(1, 1));
    // Publish is debounced: the pause flag is set synchronously, the running
    // flag follows a microtask later. Resume needs both settled.
    await waitSync(() => h.state.paused && !h.state.running, 'paused and settled');
    await route('/dsh-go/v1/turns/resume', (body) {
      expect(body['sessionId'], 'S');
      return {'resumed': true, 'sessionId': 'S', 'fromTurn': 1, 'turn': 2};
    });
    expect(await h.chat.resumeTurn(), isTrue);
    expect(h.state.paused, isFalse);
    // The continuation turn starts and keeps the pause state off.
    push(_event('turn/start', 2, {'turn': 2}));
    await waitSync(() => h.observedTurns.contains(2), 'continuation turn');
    expect(h.state.paused, isFalse);
  });

  test('an expired pause point clears the banner without an error row', () async {
    h = await SyncHarness.start();
    await waitSync(() => h.state.controlReady && h.follows.isNotEmpty, 'synced');
    await route('/dsh-go/v1/turns', (_) => {'supported': true, 'version': 1, 'pause': true, 'resume': true});
    await route('/dsh-go/v1/turns/pause', (_) => {'paused': true, 'sessionId': 'S', 'turn': 1});
    expect(await h.chat.pauseTurn(), isTrue);
    push(_pausedEnd(1, 1));
    // Publish is debounced: the pause flag is set synchronously, the running
    // flag follows a microtask later. Resume needs both settled.
    await waitSync(() => h.state.paused && !h.state.running, 'paused and settled');
    // A 404 with the Host's error code: the point is gone, not a failure.
    h.host.httpRoutes['/dsh-go/v1/turns/resume'] = (request) async {
      request.response.statusCode = 404;
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({'error': {'code': 'turn-pause-expired', 'message': 'no pause point'}}));
      await request.response.close();
    };
    expect(await h.chat.resumeTurn(), isFalse);
    expect(h.state.paused, isFalse);
    expect(h.state.error, isNull, reason: 'an expired point is a settled state, not a failure');
  });

  test('a newer completed turn clears a stale pause banner', () async {
    h = await SyncHarness.start();
    await waitSync(() => h.state.controlReady && h.follows.isNotEmpty, 'synced');
    push(_pausedEnd(1, 1));
    await waitSync(() => h.state.paused, 'paused');
    // 用户放弃暂停直接发新消息：新一轮正常收尾后，暂停条不再成立。
    push(_event('turn/start', 2, {'turn': 2}));
    push(_event('turn/end', 3, {'turn': 2, 'reason': 'completed'}));
    await waitSync(() => !h.state.paused, 'next real end');
    expect(h.state.paused, isFalse);
  });
}
