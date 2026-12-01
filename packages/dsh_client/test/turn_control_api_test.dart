import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

class _RelayOnly extends DshCarrier {
  final calls = <String>[];
  @override
  String get kind => 'relay-fixture';
  @override
  DshTracer? get tracer => null;
  @override
  Future<RpcResult> call(String endpoint, Map<String, Object?> args, {Duration? timeout}) async {
    calls.add(endpoint);
    throw StateError('turn control must not use relay RPC');
  }

  @override
  Future<DshMuxLink> openLink(MuxOptions options) => throw StateError('unexpected link');
  @override
  Future<void> close() async {}
}

void main() {
  late HttpServer server;
  late DshClient client;
  late Future<void> Function(HttpRequest request) handler;
  final requests = <String>[];

  Future<void> reply(HttpRequest request, int status, Object body) async {
    request.response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(body));
    await request.response.close();
  }

  setUp(() async {
    requests.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    handler = (request) => reply(request, 404, {});
    server.listen((request) async {
      requests.add('${request.method} ${request.uri.path}');
      await handler(request);
    });
    client = DshClient(
      DshConnection(
        Uri.parse('http://127.0.0.1:${server.port}'),
        cookie: DshCookie(name: 'dsh-auth-fixture', value: 'test-cookie', authority: '127.0.0.1:${server.port}'),
      ),
    );
  });

  tearDown(() async {
    await client.close();
    await server.close(force: true);
  });

  test('capability requires pause and resume together, and never trusts a page', () async {
    handler = (request) => reply(request, 200, {'supported': true, 'version': 1, 'pause': true, 'resume': true});
    expect(await client.supportsTurnControl(), isTrue);
    for (final body in [
      {'supported': true, 'version': 1, 'pause': true},
      {'supported': true, 'version': 1, 'pause': false, 'resume': true},
      {'supported': true, 'version': 1, 'pause': true, 'resume': false},
      {'supported': false, 'version': 1, 'pause': true, 'resume': true},
      <String, Object?>{},
    ]) {
      handler = (request) => reply(request, 200, body);
      expect(await client.supportsTurnControl(), isFalse, reason: jsonEncode(body));
    }
    handler = (request) async {
      request.response.headers.contentType = ContentType.html;
      request.response.write('{"supported":true}');
      await request.response.close();
    };
    expect(await client.supportsTurnControl(), isFalse);
    for (final status in [404, 405, 501]) {
      handler = (request) => reply(request, status, {});
      expect(await client.supportsTurnControl(), isFalse, reason: 'status $status');
    }
  });

  test('pause posts the session id and returns the paused turn', () async {
    var body = <String, Object?>{};
    handler = (request) async {
      body = jsonDecode(await utf8.decoder.bind(request).first) as Map<String, Object?>;
      await reply(request, 200, {'paused': true, 'sessionId': 's1', 'turn': 7});
    };
    expect(await client.pauseTurn('s1'), 7);
    expect(requests.single, 'POST /dsh-go/v1/turns/pause');
    expect(body, {'sessionId': 's1'});
  });

  test('pause maps the host error codes and refuses route-less hosts', () async {
    handler = (request) => reply(request, 409, {'error': {'code': 'turn-not-running', 'message': 'no active turn'}});
    await expectLater(client.pauseTurn('s1'), throwsA(isA<DshRemoteException>().having((e) => e.code, 'code', 'turn-not-running')));
    handler = (request) => reply(request, 404, {'error': {'code': 'session-not-found', 'message': 'gone'}});
    await expectLater(client.pauseTurn('gone'), throwsA(isA<DshRemoteException>().having((e) => e.code, 'code', 'session-not-found')));
    handler = (request) => reply(request, 404, {});
    await expectLater(client.pauseTurn('s1'), throwsA(isA<DshRemoteException>().having((e) => e.code, 'code', 'unavailable')));
    handler = (request) => reply(request, 500, {});
    await expectLater(client.pauseTurn('s1'), throwsA(isA<DshHttpException>()));
    handler = (request) => reply(request, 200, {'paused': true});
    await expectLater(client.pauseTurn('s1'), throwsA(isA<DshProtocolException>()));
    handler = (request) => reply(request, 200, {'paused': true, 'turn': 0});
    await expectLater(client.pauseTurn('s1'), throwsA(isA<DshProtocolException>()));
  });

  test('resume returns the continuation turn; expiry is a distinct code', () async {
    handler = (request) => reply(request, 200, {'resumed': true, 'sessionId': 's1', 'fromTurn': 3, 'turn': 4});
    expect(await client.resumeTurn('s1'), 4);
    handler = (request) => reply(request, 404, {'error': {'code': 'turn-pause-expired', 'message': 'no pause point'}});
    await expectLater(client.resumeTurn('s1'), throwsA(isA<DshRemoteException>().having((e) => e.code, 'code', 'turn-pause-expired')));
    handler = (request) => reply(request, 200, {'resumed': true, 'fromTurn': 3});
    await expectLater(client.resumeTurn('s1'), throwsA(isA<DshProtocolException>()));
  });

  test('a relay-only carrier never invents pause or resume', () async {
    final relay = DshClient.withCarrier(_RelayOnly());
    expect(await relay.supportsTurnControl(), isFalse);
    await expectLater(relay.pauseTurn('s1'), throwsA(isA<DshRemoteException>()));
    await expectLater(relay.resumeTurn('s1'), throwsA(isA<DshRemoteException>()));
    await relay.close();
  });

  test('session ids are validated before anything goes on the wire', () async {
    for (final bad in ['', 'a b', 'x' * 257]) {
      expect(() => client.pauseTurn(bad), throwsArgumentError, reason: bad);
      expect(() => client.resumeTurn(bad), throwsArgumentError, reason: bad);
    }
    expect(requests, isEmpty);
  });
}
