// Run temporarily as app/test/pr5_diag_ready_test.dart, outside the bundle inventory.
import 'dart:async';
import 'dart:io';

import 'package:dsh_app/collab/collab_session_book.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _limit = Duration(seconds: 5);

Future<String> _probe(Directory root) async {
  const seed = CollabSessionOwner(
    sessionId: 'pr5-disk-only',
    kind: CollabSessionKind.team,
    ownerId: 'pr5-team',
    label: 'restore sentinel',
  );
  await CollabSessionBook(root).save({seed.sessionId: seed});
  final container = ProviderContainer(
    overrides: [collabSessionRootProvider.overrideWithValue(() async => root)],
  );
  try {
    // listen starts the real provider. Only disk restoration can publish the seed.
    // Neither pin awaits after publishing state. The default async Completer lets
    // that stack (including Base's finally) unwind before the first ready read.
    final restored = Completer<void>();
    container.listen(collabSessionBookProvider, (_, owners) {
      if (!restored.isCompleted && owners.containsKey(seed.sessionId)) restored.complete();
    });
    expect(container.read(collabSessionBookProvider), isEmpty);
    await restored.future.timeout(_limit, onTimeout: () => fail('Disk restoration not observed; ready not read'));
    final owners = container.read(collabSessionBookProvider);
    expect(owners, hasLength(1));
    expect(owners[seed.sessionId]?.toJson(), seed.toJson());

    // Only this deadline counts. Errors from ready itself, even a TimeoutException, propagate.
    final firstRead = container.read(collabSessionBookProvider.notifier).ready;
    var expired = false;
    await firstRead.timeout(_limit, onTimeout: () {
      expired = true;
    });
    return expired ? 'TIMEOUT_REPRODUCED' : 'COMPLETED';
  } finally {
    container.dispose();
  }
}

void main() {
  test('PR5 first ready read after observed disk restoration', () async {
    const side = String.fromEnvironment('DIAG_SIDE');
    expect(side, isIn(['base', 'head']), reason: 'Pass --dart-define=DIAG_SIDE=base or head');
    final root = await Directory.systemTemp.createTemp('pr5-ready-');
    final String result;
    try {
      result = await _probe(root);
    } finally {
      await root.delete(recursive: true);
    }
    // ignore: avoid_print
    print('PR5_READY_PROBE side=$side restored=true result=$result limit_ms=${_limit.inMilliseconds}');
    expect(result, side == 'base' ? 'TIMEOUT_REPRODUCED' : 'COMPLETED');
  });
}
