// Measure the auto-approve Golden's split viewport, not the input glass,
// the last glyph, or the fade shader. All coordinates are logical pixels.
import 'package:dsh_app/pets/pet_signals.dart';
import 'package:dsh_app/ui/chat/chat_header.dart';
import 'package:dsh_app/ui/chat/chat_list.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/chat/composer.dart';
import 'package:dsh_app/ui/chat/dock/goal_bar.dart';
import 'package:dsh_app/ui/chat/dock/todo_bar.dart';
import 'package:dsh_app/ui/chat/empty_state.dart';
import 'package:dsh_app/ui/chat/run_info.dart';
import 'package:dsh_app/ui/chat/shared/conversation_scroll_engine.dart';
import 'package:dsh_app/ui/chat/widgets/activity_strip.dart';
import 'package:dsh_app/ui/chat/widgets/approval_card.dart';
import 'package:dsh_app/ui/chat/widgets/live_clock.dart';
import 'package:dsh_app/ui/chat/widgets/permission_pill.dart';
import 'package:dsh_app/ui/chat/widgets/tool_row.dart';
import 'package:dsh_app/ui/chat/widgets/whale_tail.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';
import 'support/sample_chat.dart';

// Only used for the dynamic cases. Without a decoded sprite PetLayer would
// otherwise overwrite the test's headroom with zero after every frame.
class _Headroom extends PetHeadroomController {
  @override
  void set(double value) {}

  void report(double value) => super.set(value);
}

const _evidence = bool.fromEnvironment('VIEWPORT_EVIDENCE');

Future<({Finder first, Finder last})> _open(WidgetTester tester, Brightness brightness, {_Headroom? pet}) async {
  final state = autoApproveState();
  final harness = ChatHarness(
    session: 's1',
    states: {'s1': state},
    extra: [if (pet != null) petHeadroomProvider.overrideWith(() => pet)],
  );
  await tester.pumpWidget(testApp(const ChatScreen(), brightness: brightness, overrides: harness.overrides));
  await pumpFrames(tester, 10);

  final list = find.byType(ChatList);
  expect(Theme.of(tester.element(list)).brightness, brightness);
  expect(tester.widget<ChatList>(list).bottomExtent, isNull);
  Finder row(String key) => find.descendant(of: list, matching: find.byKey(ValueKey(key)));
  final last = row(state.items.last.key);
  // A real, still-outstanding host request, already answered on the client.
  final tool = tester.widget<ToolRow>(find.descendant(of: last, matching: find.byType(ToolRow)));
  expect(tool.item.pendingApproval?.eventId, approval.eventId);
  expect(tool.autoAnswered, contains(approval.eventId));
  expect(find.byType(ApprovalCard), findsNothing);
  expect(tester.widget<ActivityStrip>(find.byType(ActivityStrip)).activity.kind, ActivityKind.tool);
  expect(find.text('自动允许中'), findsOneWidget);
  expect(find.byType(TodoBar), findsNothing);
  expect(find.byType(GoalBar), findsNothing);
  return (first: row(state.items.first.key), last: last);
}

({double columnTop, double rowBottom}) _checkPinned(WidgetTester tester, Finder last, double expectedGap) {
  final list = find.byType(ChatList);
  final column = find.ancestor(of: find.byType(Composer), matching: find.byType(SafeArea));
  final top = tester.getTopLeft(column).dy;
  final bottom = tester.getBottomLeft(last).dy;
  final engine = tester.widget<ConversationViewport>(find.byType(ConversationViewport)).engine;
  final position = engine.scroll.position;
  expect(position.maxScrollExtent, greaterThan(position.minScrollExtent));
  expect(position.pixels, closeTo(position.maxScrollExtent, 0.5));
  expect(engine.pinned, isTrue);
  expect(engine.jumpVisible.value, isFalse);
  expect(find.byType(ConversationJumpButton).hitTestable(), findsNothing);
  expect(tester.getBottomLeft(list).dy, closeTo(top, 0.5));
  final context = tester.element(list);
  final theme = Theme.of(context).brightness.name;
  final pet = ProviderScope.containerOf(context).read(petHeadroomProvider);
  final sample = '$theme: column=$top last=$bottom gap=${top - bottom} pet=$pet jump=${engine.jumpVisible.value}';
  if (_evidence) debugPrint(sample);
  expect(top - bottom, closeTo(expectedGap, 0.5), reason: sample);
  return (columnTop: top, rowBottom: bottom);
}

void main() {
  setUpAll(() async {
    await loadTestFonts();
    await WhaleSprites.load();
  });

  setUp(() {
    final savedChatClock = chatClock;
    final savedRunClock = runClock;
    addTearDown(() {
      chatClock = savedChatClock;
      runClock = savedRunClock;
    });
    chatClock = runClock = () => DateTime(2026, 10, 23, 15, 20);
  });

  testWidgets('auto-approve: both themes keep 32dp above the column and count the safe inset once', (tester) async {
    ({double columnTop, double rowBottom})? reference;
    for (final brightness in Brightness.values) {
      usePhoneView(tester);
      final rows = await _open(tester, brightness);
      final container = ProviderScope.containerOf(tester.element(find.byType(ChatList)));
      expect(container.read(petHeadroomProvider), 0);
      final original = _checkPinned(tester, rows.last, 32);
      final strip = tester.getRect(find.byType(ActivityStrip));
      final chip = tester.getRect(find.byType(StripRiskChip));
      expect(strip.top, closeTo(original.columnTop, 0.5));
      expect(chip.top, closeTo(strip.top, 0.5));
      expect(chip.height, closeTo(strip.height, 0.5));
      expect(chip.left, greaterThan(strip.right));
      if (reference != null) {
        expect(original.columnTop, closeTo(reference.columnTop, 0.5));
        expect(original.rowBottom, closeTo(reference.rowBottom, 0.5));
      }
      reference = original;

      // At DPR 2 this increases the bottom inset from 16 to 40dp.
      tester.view.padding = tester.view.viewPadding = const FakeViewPadding(top: 48, bottom: 80);
      await pumpFrames(tester);
      final inset = _checkPinned(tester, rows.last, 32);
      expect(original.columnTop - inset.columnTop, closeTo(24, 0.5));
      // Start the other theme with its own provider scope and scroll engine.
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  for (final brightness in Brightness.values) {
    testWidgets('auto-approve: pet and jump guards preserve the reading position (${brightness.name})', (tester) async {
      usePhoneView(tester);
      // Give this same transcript enough travel to reveal the jump button.
      tester.view.physicalSize = const Size(780, 1200);
      final pet = _Headroom();
      final rows = await _open(tester, brightness, pet: pet);
      final list = find.byType(ChatList);
      final container = ProviderScope.containerOf(tester.element(list));
      Future<void> report(double height) async {
        pet.report(height);
        await pumpFrames(tester);
        expect(container.read(petHeadroomProvider), height);
      }

      for (final (height, gap) in const [(20.0, 32.0), (66.8, 66.8), (0.0, 32.0)]) {
        await report(height);
        _checkPinned(tester, rows.last, gap);
      }

      final scroll = find.descendant(of: list, matching: find.byType(CustomScrollView));
      final engine = tester.widget<ConversationViewport>(find.byType(ConversationViewport)).engine;
      final position = engine.scroll.position;
      await tester.drag(scroll, Offset(0, position.extentBefore + position.viewportDimension));
      await pumpFrames(tester, 10);
      expect(position.pixels, closeTo(position.minScrollExtent, 0.5));
      final first = tester.getRect(rows.first);
      final listBottom = tester.getBottomLeft(list).dy;
      expect(first.height, greaterThan(0));
      expect(first.top, greaterThanOrEqualTo(tester.getBottomLeft(find.byType(ChatHeader)).dy));
      expect(first.bottom, lessThan(listBottom));

      // The last row is now off screen. Check the button's real placement
      // (18dp below + 44dp high) as well as the scroll anchor's 8dp margin.
      final jump = find.byType(ConversationJumpButton);
      expect(tester.widget<ConversationJumpButton>(jump).waiting, 0);
      expect(listBottom - tester.getTopLeft(jump).dy, closeTo(62, 0.5));
      for (final (height, pad) in const [(66.8, 70.0), (100.0, 100.0), (0.0, 70.0)]) {
        await report(height);
        expect(engine.pinned, isFalse);
        expect(engine.jumpVisible.value, isTrue);
        expect(jump.hitTestable(), findsOneWidget);
        final top = tester.getTopLeft(rows.first).dy;
        final reserved = position.viewportDimension * (1 - tester.widget<CustomScrollView>(scroll).anchor);
        final sample = '${brightness.name}: first=$top reserved=$reserved pet=$height jump=${engine.jumpVisible.value}';
        if (_evidence) debugPrint(sample);
        expect(top, closeTo(first.top, 0.5), reason: sample);
        expect(reserved, closeTo(pad, 0.5), reason: sample);
      }
      await tester.tap(jump);
      await pumpFrames(tester, 10);
      _checkPinned(tester, rows.last, 32);
    });
  }
}
