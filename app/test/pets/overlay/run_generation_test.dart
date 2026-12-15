// Run instance keys and generation authority (Rev.4.2 §7.1).

import 'dart:convert';

import 'package:dsh_app/pets/clip_identity.dart';
import 'package:dsh_app/pets/pet_mood.dart';
import 'package:dsh_app/pets/pet_state.dart';
import 'package:dsh_app/pets/run_generation.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Counter extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state = state + 1;
}

final _counterProvider = NotifierProvider<_Counter, int>(_Counter.new);

PetRun _run({
  HostRef host = HostRef.local,
  String sessionId = 's1',
  bool subagent = false,
  String? root,
  DateTime? since,
}) => PetRun(host, sessionId, subagent: subagent, root: root, since: since);

void main() {
  group('RunInstanceKey', () {
    test('canonical is a JSON array with the exact field order', () {
      final key = RunInstanceKey.tryCreate(
        hostKind: 'local',
        hostId: 'local',
        sessionId: 's1',
        rootSessionId: 'root',
        observedSinceMs: 1234,
      )!;
      expect(key.canonical, jsonEncode(['local', 'local', 's1', 'root', '', '1234']));
    });

    test('attemptId wins and observedSinceMs no longer affects the key', () {
      final a = RunInstanceKey.tryCreate(
        hostKind: 'ssh',
        hostId: 'box',
        sessionId: 's1',
        rootSessionId: 's1',
        attemptId: 'attempt-1',
        observedSinceMs: 1,
      )!;
      final b = RunInstanceKey.tryCreate(
        hostKind: 'ssh',
        hostId: 'box',
        sessionId: 's1',
        rootSessionId: 's1',
        attemptId: 'attempt-1',
        observedSinceMs: 999,
      )!;
      final c = RunInstanceKey.tryCreate(
        hostKind: 'ssh',
        hostId: 'box',
        sessionId: 's1',
        rootSessionId: 's1',
        attemptId: 'attempt-2',
      )!;
      expect(a, b);
      expect(a.canonical, jsonEncode(['ssh', 'box', 's1', 's1', 'attempt-1', '']));
      expect(a, isNot(c));
    });

    test('missing required fields produce no key', () {
      expect(RunInstanceKey.fromTarget(const PetTarget(HostRef.local, 's1'), const []), isNull);
      expect(RunInstanceKey.tryCreate(hostKind: null, hostId: 'x', sessionId: 's1', rootSessionId: 's1'), isNull);
      expect(RunInstanceKey.tryCreate(hostKind: 'local', hostId: '', sessionId: 's1', rootSessionId: 's1'), isNull);
      expect(RunInstanceKey.tryCreate(hostKind: 'local', hostId: 'x', sessionId: '', rootSessionId: 's1'), isNull);
      expect(RunInstanceKey.tryCreate(hostKind: 'local', hostId: 'x', sessionId: 's1', rootSessionId: ''), isNull);
    });

    test('fromTarget prefers a top-level run over a subagent run', () {
      final top = _run(since: DateTime.fromMillisecondsSinceEpoch(500), root: 'root-a');
      final sub = _run(subagent: true, since: DateTime.fromMillisecondsSinceEpoch(100), root: 'root-b');
      final key = RunInstanceKey.fromTarget(const PetTarget(HostRef.local, 's1'), [sub, top])!;
      expect(key.canonical, jsonEncode(['local', 'local', 's1', 'root-a', '', '500']));
    });

    test('fromTarget falls back to a subagent run and ignores other sessions/hosts', () {
      final other = _run(sessionId: 's2', since: DateTime.fromMillisecondsSinceEpoch(1));
      final sub = _run(subagent: true, since: DateTime.fromMillisecondsSinceEpoch(200), root: 'root-b');
      final key = RunInstanceKey.fromTarget(const PetTarget(HostRef.local, 's1'), [other, sub])!;
      expect(key.canonical, jsonEncode(['local', 'local', 's1', 'root-b', '', '200']));
    });

    test('relay display name is not part of the key; host id and kind are', () {
      final a = RunInstanceKey.fromTarget(PetTarget(const HostRef.relay('dev-1', name: 'Desk'), 's1'), [
        _run(
          host: const HostRef.relay('dev-1', name: 'Desk'),
          since: DateTime.fromMillisecondsSinceEpoch(10),
        ),
      ])!;
      final b = RunInstanceKey.fromTarget(PetTarget(const HostRef.relay('dev-1', name: 'Renamed'), 's1'), [
        _run(
          host: const HostRef.relay('dev-1', name: 'Renamed'),
          since: DateTime.fromMillisecondsSinceEpoch(10),
        ),
      ])!;
      expect(a, b);
      expect(a.canonical, isNot(contains('Desk')));
      expect(a.canonical, contains('dev-1'));

      final c = RunInstanceKey.fromTarget(PetTarget(const HostRef.ssh('dev-1'), 's1'), [
        _run(host: const HostRef.ssh('dev-1'), since: DateTime.fromMillisecondsSinceEpoch(10)),
      ])!;
      expect(a, isNot(c));
    });

    test('null since stays an empty canonical component', () {
      final key = RunInstanceKey.fromTarget(const PetTarget(HostRef.local, 's1'), [_run()])!;
      expect(key.observedSinceMs, isNull);
      expect(key.canonical, jsonEncode(['local', 'local', 's1', 's1', '', '']));
    });
  });

  group('RunGenerationAuthority', () {
    test('starts at generation 1 and moves to 2 on the first observable run', () {
      final authority = RunGenerationAuthority();
      expect(authority.current, 1);
      expect(authority.currentKey, isNull);
      expect(authority.saturated, isFalse);
      authority.observe(const PetTarget(HostRef.local, 's1'), [_run(since: DateTime.fromMillisecondsSinceEpoch(100))]);
      expect(authority.current, 2);
      expect(authority.currentKey, isNotNull);
    });

    test('same key keeps the generation; changed since bumps it', () {
      final authority = RunGenerationAuthority();
      final target = const PetTarget(HostRef.local, 's1');
      authority.observe(target, [_run(since: DateTime.fromMillisecondsSinceEpoch(100))]);
      expect(authority.current, 2);
      authority.observe(target, [_run(since: DateTime.fromMillisecondsSinceEpoch(100))]);
      expect(authority.current, 2);
      authority.observe(target, [_run(since: DateTime.fromMillisecondsSinceEpoch(101))]);
      expect(authority.current, 3);
    });

    test('root change bumps the generation', () {
      final authority = RunGenerationAuthority();
      final target = const PetTarget(HostRef.local, 's1');
      authority.observe(target, [_run(root: 'r1', since: DateTime.fromMillisecondsSinceEpoch(1))]);
      authority.observe(target, [_run(root: 'r2', since: DateTime.fromMillisecondsSinceEpoch(1))]);
      expect(authority.current, 3);
    });

    test('relay display name changes do not bump the generation', () {
      final authority = RunGenerationAuthority();
      authority.observe(PetTarget(const HostRef.relay('dev'), 's1'), [
        _run(
          host: const HostRef.relay('dev', name: 'A'),
          since: DateTime.fromMillisecondsSinceEpoch(1),
        ),
      ]);
      authority.observe(PetTarget(const HostRef.relay('dev'), 's1'), [
        _run(
          host: const HostRef.relay('dev', name: 'B'),
          since: DateTime.fromMillisecondsSinceEpoch(1),
        ),
      ]);
      expect(authority.current, 2);
    });

    test('no target, no matching run or missing key fields keep state and record noRun', () {
      final authority = RunGenerationAuthority();
      final target = const PetTarget(HostRef.local, 's1');
      authority.observe(target, [_run(since: DateTime.fromMillisecondsSinceEpoch(1))]);
      expect(authority.current, 2);

      authority.observe(null, [_run()]);
      expect(authority.current, 2);
      expect(authority.lastDiagnostic, 'noRun');

      authority.observe(const PetTarget(HostRef.local, 'missing'), [_run()]);
      expect(authority.current, 2);
      expect(authority.lastDiagnostic, 'noRun');

      authority.observe(target, [_run(root: '')]);
      expect(authority.current, 2);
      expect(authority.lastDiagnostic, 'noRun');
      expect(authority.currentKey, isNotNull);
    });

    test('saturation keeps generation and last key and fails closed', () {
      final target = const PetTarget(HostRef.local, 's1');
      final first = RunInstanceKey.fromTarget(target, [_run(since: DateTime.fromMillisecondsSinceEpoch(1))])!;
      final authority = RunGenerationAuthority.injected(generation: clipCounterMax, lastKey: first);
      authority.observe(target, [_run(since: DateTime.fromMillisecondsSinceEpoch(2))]);
      expect(authority.saturated, isTrue);
      expect(authority.current, clipCounterMax);
      expect(authority.currentKey, first);
      expect(authority.lastDiagnostic, 'generationSaturated');

      authority.observe(target, [_run(since: DateTime.fromMillisecondsSinceEpoch(3))]);
      expect(authority.current, clipCounterMax);
      expect(authority.currentKey, first);
    });

    test('saturation also applies to the first observed key', () {
      final authority = RunGenerationAuthority.injected(generation: clipCounterMax);
      authority.observe(const PetTarget(HostRef.local, 's1'), [_run(since: DateTime.fromMillisecondsSinceEpoch(1))]);
      expect(authority.saturated, isTrue);
      expect(authority.current, clipCounterMax);
      expect(authority.currentKey, isNull);
    });
  });

  group('runGenerationAuthorityProvider', () {
    test('returns the same instance from one container', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final first = container.read(runGenerationAuthorityProvider);
      final second = container.read(runGenerationAuthorityProvider);
      expect(identical(first, second), isTrue);
    });

    test('business provider changes do not recreate or reset the authority', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final authority = container.read(runGenerationAuthorityProvider);
      authority.observe(const PetTarget(HostRef.local, 's1'), [_run(since: DateTime.fromMillisecondsSinceEpoch(1))]);
      container.read(_counterProvider.notifier).bump();
      expect(container.read(_counterProvider), 1);
      final again = container.read(runGenerationAuthorityProvider);
      expect(identical(authority, again), isTrue);
      expect(again.current, 2);
    });

    test('a new container starts a fresh authority at generation 1', () {
      final a = ProviderContainer();
      final b = ProviderContainer();
      addTearDown(a.dispose);
      addTearDown(b.dispose);
      final first = a.read(runGenerationAuthorityProvider);
      first.observe(const PetTarget(HostRef.local, 's1'), [_run(since: DateTime.fromMillisecondsSinceEpoch(1))]);
      final second = b.read(runGenerationAuthorityProvider);
      expect(identical(first, second), isFalse);
      expect(second.current, 1);
    });
  });
}
