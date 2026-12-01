import 'package:dsh_app/state/active_work.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// 后台保活租约（V5.0.5 · P0 · 5）：名字计数在 Dart 侧，原生侧只管起停。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('test/active-work');
  final calls = <Map<Object?, Object?>>[];

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, ActiveWork.method);
      calls.add(Map<Object?, Object?>.from(call.arguments as Map));
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  ActiveWork make() => ActiveWork(channel: channel);

  test('挂上就通知原生，重复挂不会重复开服务', () async {
    final work = make();
    await work.hold('council:r1');
    await work.hold('council:r1');
    expect(calls, [
      {'name': 'council:r1', 'active': true},
    ]);
    expect(work.held, {'council:r1'});
    expect(work.isBusy, isTrue);
  });

  test('两位同时跑：只在前台服务该退的时候发一次释放', () async {
    final work = make();
    await work.hold('council:r1');
    await work.hold('team:t1');
    await work.release('council:r1');
    await work.release('team:t1');
    expect(calls.map((c) => '${c['name']}:${c['active']}'), [
      'council:r1:true',
      'team:t1:true',
      'council:r1:false',
      'team:t1:false',
    ]);
    expect(work.isBusy, isFalse);
  });

  test('摘一个没挂过的名字什么都不发', () async {
    final work = make();
    await work.release('council:none');
    expect(calls, isEmpty);
    expect(work.held, isEmpty);
  });

  test('releaseAll 逐条释放，进程退出后不会留下租约', () async {
    final work = make();
    await work.hold('council:r1');
    await work.hold('team:t1');
    await work.releaseAll();
    expect(work.held, isEmpty);
    expect(calls.where((c) => c['active'] == false).length, 2);
  });

  test('空白名字被忽略：不会凭空开一个前台服务', () async {
    final work = make();
    await work.hold('   ');
    expect(calls, isEmpty);
    expect(work.held, isEmpty);
  });

  test('原生侧没有这个方法时静默降级，运行不受影响', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    final work = make();
    await work.hold('council:r1');
    // 名字照样记下：界面与诊断还能看到「有几个在跑」，只是没有保活。
    expect(work.isBusy, isTrue);
    await work.release('council:r1');
    expect(work.isBusy, isFalse);
  });

  test('原生侧报错也不会把异常抛给编排器', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'foreground_service_denied');
    });
    final work = make();
    await expectLater(work.hold('council:r1'), completes);
    expect(work.held, {'council:r1'});
  });
}
