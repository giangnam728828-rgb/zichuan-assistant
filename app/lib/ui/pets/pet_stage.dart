// The chat page's pet (docs/design/pets.md §2). [PetStage] lays a layer over
// the page (the list's layout untouched); the pet stands on the top edge of the
// topmost capsule above the composer ([PetPerch]), following it through a layer
// link in the same frame, hops when that changes, walks about now and then,
// sleeps when left alone, reacts to taps, drags and long presses, and raises a
// bubble when a turn ends or something waits in another conversation. Only its
// body takes touches.
//
// Interaction: tap left / right, a quick run of taps tickles, drag, sleep
// after 60 s idle. The overlay twin lives in Kotlin.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../pets/pet_mood.dart';
import '../../pets/pet_overlay_bridge.dart';
import '../../pets/pet_pack.dart';
import '../../pets/pet_pointer_claims.dart';
import '../../pets/pet_prefs.dart';
import '../../pets/pet_sheets.dart';
import '../../pets/pet_signals.dart';
import '../../pets/pet_state.dart';
import '../../state/chat_state.dart';
import '../../state/hosts_state.dart';
import '../../state/sessions_state.dart';
import '../../state/ui_mode_state.dart';
import '../chat/widgets/approval_card.dart';
import '../chat/widgets/question_card.dart';
import '../common/discard_guard.dart';
import '../theme/theme.dart';
import 'pet_bubble.dart';
import 'pet_drag_direction.dart';
import 'pet_menu.dart';
import 'pet_perch.dart';
import 'pet_sprite.dart';

/// Geometry and timing shared with the tests.
abstract final class PetMetrics {
  /// The body keeps this far from either end of its perch.
  static const inset = 16.0;

  /// Areas the pet keeps out of grow by this on each side.
  static const avoidGap = 8.0;

  /// The bubble keeps this far from the page's edges.
  static const bubbleMargin = 16.0;

  /// The highest point of a hop above the straight line.
  static const hopHeight = 18.0;
  static const hop = Duration(milliseconds: 380);

  /// Walking speed along the perch, logical px per second.
  static const walkSpeed = 28.0;

  /// How far a walk goes, as a share of the perch.
  static const walkMin = 0.08;
  static const walkMax = 0.2;

  /// Between walks: 45 s – 5 min, about 2 min on average.
  static const roamEvery = PetEvery();

  /// The lift while held.
  static const dragLift = 10.0;

  /// A drag starts after this much movement.
  static const dragSlop = 6.0;

  /// A tickle: this many taps within [tickleWithin].
  static const tickleTaps = 3;
  static const tickleWithin = Duration(milliseconds: 1100);

  /// Tapping on through a tickle into this many taps annoys it, when the pack
  /// has an `annoyed` reaction.
  static const annoyedTaps = 6;
}

/// The pet over the chat page. Wrap the page body; capsules inside report
/// with [PetPerch], panels that should send it away with [PetCover], areas
/// it keeps out of with [PetAvoid].
class PetStage extends ConsumerStatefulWidget {
  const PetStage({super.key, this.sessionId, this.aside = false, required this.child});

  /// The conversation the page shows (null: a new chat). The pet reads what
  /// it is doing from here.
  final String? sessionId;

  /// A phone on its side is typing: the bars fold away, the pet stays on
  /// the composer.
  final bool aside;
  final Widget child;

  @override
  ConsumerState<PetStage> createState() => _PetStageState();
}

class _PetStageState extends ConsumerState<PetStage> {
  final _registry = PerchRegistry();
  final _content = GlobalKey();
  final _scrolling = ValueNotifier<bool>(false);

  @override
  void dispose() {
    _registry.dispose();
    _scrolling.dispose();
    super.dispose();
  }

  /// Go and look: the conversation on screen scrolls to what waits (or its
  /// newest reply); another conversation opens.
  Future<void> _reveal(PetTarget target, PetBubbleKind kind) async {
    final here = ref.read(activeHostProvider) == target.host && ref.read(currentSessionProvider) == target.sessionId;
    if (here) {
      _scrollTo(kind);
      return;
    }
    if (!await DiscardGuard.confirmLeave(context) || !mounted) return;
    ref.read(activeHostProvider.notifier).select(target.host);
    ref.read(currentSessionProvider.notifier).select(target.sessionId);
  }

  /// Brings the waiting card (or the latest reply) into view.
  void _scrollTo(PetBubbleKind kind) {
    final root = _content.currentContext;
    if (root == null) return;
    final duration = AppMotion.of(context, AppMotion.emphasized);
    BuildContext? card;
    if (kind.waits) {
      void visit(Element e) {
        if (card != null) return;
        final w = e.widget;
        if (w is ApprovalCard || w is QuestionCard) {
          card = e;
          return;
        }
        e.visitChildElements(visit);
      }

      root.visitChildElements(visit);
    }
    if (card case final card?) {
      unawaited(Scrollable.ensureVisible(card, alignment: 1, duration: duration, curve: AppMotion.std));
      return;
    }
    // The newest content: the bottom of the conversation's list.
    ScrollableState? list;
    var tallest = 0.0;
    void find(Element e) {
      if (e is StatefulElement && e.state is ScrollableState) {
        final s = e.state as ScrollableState;
        final box = e.renderObject;
        if (s.widget.axis == Axis.vertical && box is RenderBox && box.hasSize && box.size.height > tallest) {
          tallest = box.size.height;
          list = s;
        }
      }
      e.visitChildElements(find);
    }

    root.visitChildElements(find);
    final position = list?.position;
    if (position == null || !position.hasContentDimensions) return;
    if (duration == Duration.zero) {
      position.jumpTo(position.maxScrollExtent);
    } else {
      unawaited(position.animateTo(position.maxScrollExtent, duration: duration, curve: AppMotion.std));
    }
  }

  @override
  Widget build(BuildContext context) {
    // The overlay outside the app hears every state while the chat lives.
    ref.listen<void>(petOverlayBridgeProvider, (_, _) {});
    return PetPerchScope(
      registry: _registry,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => ref.read(petInteractionProvider.notifier).touch(),
        child: NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (n is ScrollStartNotification) _scrolling.value = true;
            if (n is ScrollEndNotification) _scrolling.value = false;
            return false;
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              _FocusReporter(
                sessionId: widget.sessionId,
                child: KeyedSubtree(key: _content, child: widget.child),
              ),
              Positioned.fill(
                child: PetLayer(registry: _registry, aside: widget.aside, scrolling: _scrolling, onReveal: _reveal),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What the page's conversation is doing, for [_FocusReporter] (null: a new chat).
final _pageFocusProvider = Provider.autoDispose.family<PetFocus?, String?>((ref, id) {
  if (id == null) return null;
  final host = ref.watch(activeHostProvider);
  final compacting = ref.watch(petCompactingProvider(id));
  return ref.watch(chatProvider(id).select((s) => petFocusOf(host, id, s, compacting: compacting)));
});

/// Tells the pet what the conversation on screen is doing (its activity,
/// compaction, an open card), from the page's own chat state.
///
/// Through a subscription, not this widget's builds: with the app in the
/// background there are no frames, and the pet out there still has to see the
/// turn end. A frozen 「running」 would keep it working and swallow the turn's
/// 做完了 (a new round, as far as it could tell), while the notification stays
/// silent for the pet to say it (`ResultSilence`).
class _FocusReporter extends ConsumerStatefulWidget {
  const _FocusReporter({required this.sessionId, required this.child});

  final String? sessionId;
  final Widget child;

  @override
  ConsumerState<_FocusReporter> createState() => _FocusReporterState();
}

class _FocusReporterState extends ConsumerState<_FocusReporter> {
  late final PetFocusController _focus;
  ProviderSubscription<PetFocus?>? _sub;

  @override
  void initState() {
    super.initState();
    _focus = ref.read(petFocusProvider.notifier);
    _follow();
  }

  @override
  void didUpdateWidget(_FocusReporter old) {
    super.didUpdateWidget(old);
    if (old.sessionId != widget.sessionId) _follow();
  }

  void _follow() {
    _sub?.close();
    _sub = ref.listenManual(_pageFocusProvider(widget.sessionId), (_, next) => _report(next), fireImmediately: true);
  }

  void _report(PetFocus? focus) {
    // Not while building (the first report comes from initState): right after.
    scheduleMicrotask(() {
      if (mounted) _focus.report(focus);
    });
  }

  @override
  void dispose() {
    _sub?.close();
    final focus = _focus;
    // The page is gone: nothing on screen.
    scheduleMicrotask(() => focus.report(null));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The pet itself, over the whole stage. Hit tests only on its body and its
/// bubble.
class PetLayer extends ConsumerStatefulWidget {
  const PetLayer({super.key, required this.registry, this.aside = false, this.scrolling, this.onReveal});

  final PerchRegistry registry;
  final bool aside;

  /// The page's list is scrolling (no walks then).
  final ValueListenable<bool>? scrolling;

  /// Go and look at [target] (a tapped bubble, a tap while it rings).
  final void Function(PetTarget target, PetBubbleKind kind)? onReveal;

  /// Dice for walks, idle rotation and celebrations (tests seed it).
  static math.Random random = math.Random();

  @override
  ConsumerState<PetLayer> createState() => PetLayerState();
}

class PetLayerState extends ConsumerState<PetLayer> with TickerProviderStateMixin {
  // ── Where it stands ──
  PerchSpot? _spot;
  Size _stage = Size.zero;
  Offset _stageGlobal = Offset.zero;
  List<Rect> _avoid = const [];
  bool _covered = false;

  /// Its foot point at the last check, in stage coordinates (a hop starts there).
  Offset? _lastFoot;
  bool _polling = false;

  late final AnimationController _hop = AnimationController(vsync: this, value: 1, duration: PetMetrics.hop)
    ..addListener(_tick);
  Offset _hopFrom = Offset.zero;

  // ── Walking ──
  late final AnimationController _walk = AnimationController(vsync: this)
    ..addListener(_tick)
    ..addStatusListener(_walked);
  double _walkFrom = 0;
  double _walkTo = 0;
  double? _roamed;
  bool _walking = false;
  bool _walkRight = false;

  // ── Held ──
  bool _dragging = false;
  double _dragFoot = 0;
  double _lift = 0;
  late final AnimationController _drop = AnimationController(vsync: this, value: 1)..addListener(_tick);
  double _dropFrom = 0;

  /// The system took this pointer away (an edge gesture, palm rejection) while
  /// it was held. The pan may still report a normal end; this mark is what
  /// tells the save that was already scheduled to stand down.
  bool _dragCancelled = false;

  /// Where a finished drag is about to be saved, as a share of the perch; null
  /// when nothing is pending. The foot reads it until the save lands, so what
  /// is drawn and what is stored never disagree.
  double? _pendingShare;

  // ── One-offs ──
  PetAnimation? _reaction;
  Timer? _reactionTimer;

  /// Idle's rotation shows its current action here (see [_armIdle]).
  PetAnimation? _variant;
  Timer? _idleTimer;

  /// The state director's current animation: a transition, a rotation pool's
  /// loop, a one-shot chain's step, a bonus, or the state's primary. Null while
  /// idle (the idle rotation owns [_variant]) and while reduced motion is on.
  PetAnimation? _base;
  Timer? _baseTimer;

  /// Bumped at every state change / drag: a stale timer callback does nothing.
  int _baseGen = 0;

  /// A state change that must wait for the running loop to reach its safe
  /// boundary before its transition clip plays (thinking → working, working →
  /// attention / idle).
  ({String from, String to, String anim})? _pendingTransition;

  /// The pet's tier while the state was entered.
  int _tier = 0;

  // Drag direction: cumulative horizontal travel of this gesture, the side
  // shown (-1 left, 0 none yet, 1 right), and the state when it went down.
  double _dragSum = 0;
  int _dragDir = 0;
  PetStateName? _stateBeforeDrag;

  /// Last idle-loop action shown when the pack rotates idle continuously
  /// (`idlePool.continuous`): the next full loop picks another, never the same.
  String? _idleRotationLast;
  Timer? _roamTimer;
  Timer? _unhideTimer;
  final List<DateTime> _taps = [];
  bool _ready = false;
  bool _bodyFullyHidden = true;
  PetStateName? _lastState;
  PetPack? _statePack;
  PetPack? _pinned;

  /// Where the foot stands now, in stage coordinates (tests).
  @visibleForTesting
  Offset? get foot => _spot == null ? null : _spot!.rect.topLeft + Offset(_footX(_spot!), 0);

  /// The perch it stands on (tests).
  @visibleForTesting
  PerchKind? get perch => _spot?.kind;

  @visibleForTesting
  bool get hopping => _hop.isAnimating;

  @visibleForTesting
  bool get walking => _walking;

  /// The animation playing now (tests).
  @visibleForTesting
  PetAnimation? get playing => _anim;
  PetAnimation? _anim;

  /// What the touch layer just did, in order, for the gesture tests and a
  /// debug log: `pointerDown`, `panStart`, `panUpdate`, `panEnd`, `panCancel`,
  /// `pointerCancel`. Nothing in the app reads this.
  @visibleForTesting
  final List<String> touchEvents = [];

  void _note(String event) {
    if (touchEvents.length > 400) touchEvents.removeAt(0);
    touchEvents.add(event);
  }

  /// In the tree (not parked by a moving global key or a closing route).
  bool _active = true;

  @override
  void initState() {
    super.initState();
    widget.registry.addListener(_schedulePoll);
  }

  @override
  void deactivate() {
    _active = false;
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    _active = true;
    _schedulePoll();
  }

  @override
  void didUpdateWidget(PetLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.registry != widget.registry) {
      oldWidget.registry.removeListener(_schedulePoll);
      widget.registry.addListener(_schedulePoll);
    }
    if (oldWidget.aside != widget.aside) _schedulePoll();
  }

  @override
  void dispose() {
    widget.registry.removeListener(_schedulePoll);
    widget.registry.occupied.value = null;
    // A stage that is going away cannot still be holding a pointer.
    PetPointerClaims.instance.clear();
    _reactionTimer?.cancel();
    _baseTimer?.cancel();
    _idleTimer?.cancel();
    _roamTimer?.cancel();
    _unhideTimer?.cancel();
    _hop.dispose();
    _walk.dispose();
    _drop.dispose();
    super.dispose();
  }

  void _tick() => setState(() {});

  DateTime get _now => ref.read(petClockProvider)();

  // ── Geometry ───────────────────────────────────────────────────────────────

  void _schedulePoll() {
    if (_polling || !mounted) return;
    _polling = true;
    SchedulerBinding.instance.addPostFrameCallback(_poll);
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  /// After every frame that happens: which perch is topmost, how wide it
  /// is, what to keep out of. Changes rebuild; the vertical position needs
  /// none (the layer link carries it, without a frame of lag).
  void _poll(Duration _) {
    _polling = false;
    if (!mounted || !_active) return;
    final stage = context.findRenderObject();
    if (stage is! RenderBox || !stage.hasSize || !stage.attached) return;
    var spots = widget.registry.spots(stage);
    if (widget.aside) {
      spots = [
        for (final s in spots)
          if (s.kind == PerchKind.composer) s,
      ];
    }
    PerchSpot? top;
    for (final s in spots) {
      if (top == null || s.rect.top < top.rect.top - 0.5) top = s;
    }
    final avoid = [for (final r in widget.registry.avoids(stage)) r.inflate(PetMetrics.avoidGap)];
    final covered = widget.registry.covered;
    final global = stage.localToGlobal(Offset.zero);
    final old = _spot;
    final moved = top?.perch != old?.perch;
    final changed =
        moved ||
        (top != null &&
            old != null &&
            ((top.rect.width - old.rect.width).abs() > 0.25 || (top.rect.left - old.rect.left).abs() > 0.25)) ||
        stage.size != _stage ||
        (global - _stageGlobal).distance > 0.01 ||
        covered != _covered ||
        !_sameRects(avoid, _avoid);
    if (moved && top != null && old != null && _lastFoot != null) {
      // Hop from where it stood to the new perch.
      _spot = top;
      _hopFrom = _lastFoot! - (top.rect.topLeft + Offset(_footX(top), 0));
      if (AppMotion.reduced(context) || _hopFrom.distance < 1 || !_visible) {
        _hop.value = 1;
      } else {
        _hop.duration = PetMetrics.hop;
        unawaited(_hop.forward(from: 0));
      }
    }
    if (changed) {
      setState(() {
        _spot = top;
        _stage = stage.size;
        _stageGlobal = global;
        _avoid = avoid;
        _covered = covered;
      });
    }
    final spot = _spot;
    _lastFoot = spot == null ? null : spot.rect.topLeft + Offset(_footX(spot), 0);
    final shown = _visible && _ready;
    // Perches lead their links once there is a pet to draw (and keep leading
    // while it fades out when covered or hidden).
    final leading = _ready && _pack != null;
    if (widget.registry.leading.value != leading) widget.registry.leading.value = leading;
    final occupied = shown ? spot?.kind : null;
    if (widget.registry.occupied.value != occupied) widget.registry.occupied.value = occupied;
    ref.read(petLayerShownProvider.notifier).set(shown);
    final pack = _pack;
    ref
        .read(petHeadroomProvider.notifier)
        .set(shown && pack != null ? (pack.baseline - pack.contentBox.top) * _scale : 0);
    // Keep watching while frames come (keyboard, strips rising).
    _polling = true;
    SchedulerBinding.instance.addPostFrameCallback(_poll);
  }

  static bool _sameRects(List<Rect> a, List<Rect> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if ((a[i].topLeft - b[i].topLeft).distance > 0.25 || a[i].size != b[i].size) return false;
    }
    return true;
  }

  PetPack? get _pack => ref.read(currentPetPackProvider);

  double get _dpr => MediaQuery.devicePixelRatioOf(context);

  double get _scale {
    final pack = _pack;
    if (pack == null) return 1;
    final prefs = ref.read(petPrefsProvider);
    return petScale(pack, prefs.size, _dpr, customHeight: prefs.customHeight);
  }

  /// Body extents left and right of the foot point, logical px.
  (double, double) _extents(PetPack pack, double s) =>
      ((pack.anchorX - pack.contentBox.left) * s, (pack.contentBox.right - pack.anchorX) * s);

  /// The range the foot may take along [spot] (its own coordinates).
  (double, double) _range(PerchSpot spot) {
    final pack = _pack;
    final w = spot.rect.width;
    if (pack == null) return (w / 2, w / 2);
    final (left, right) = _extents(pack, _scale);
    final lo = PetMetrics.inset + left;
    final hi = w - PetMetrics.inset - right;
    if (hi <= lo) return (w / 2, w / 2);
    return (lo, hi);
  }

  /// Steps [x] out of the areas it keeps out of, to the nearer side.
  double _clear(PerchSpot spot, double x) {
    final pack = _pack;
    final (lo, hi) = _range(spot);
    if (pack == null) return x.clamp(lo, hi);
    final s = _scale;
    final (left, right) = _extents(pack, s);
    final height = (pack.baseline - pack.contentBox.top) * s;
    for (final area in _avoid) {
      final r = area.shift(-spot.rect.topLeft);
      // Only what sits beside the body: above the perch, within its height.
      if (r.bottom < -height || r.top > 0) continue;
      if (x + right <= r.left || x - left >= r.right) continue;
      final before = r.left - right;
      final after = r.right + left;
      final fitsBefore = before >= lo;
      final fitsAfter = after <= hi;
      if (fitsBefore && (!fitsAfter || x - before <= after - x)) {
        x = before;
      } else if (fitsAfter) {
        x = after;
      }
    }
    return x.clamp(lo, hi);
  }

  /// Where the foot stands along [spot].
  double _footX(PerchSpot spot) {
    final (lo, hi) = _range(spot);
    if (_dragging) return _dragFoot.clamp(lo, hi);
    final prefs = ref.read(petPrefsProvider);
    final share = _walking
        ? _walkFrom + (_walkTo - _walkFrom) * _walk.value
        : (_roamed ?? _pendingShare ?? prefs.position);
    return _settle(spot, (share * spot.rect.width).clamp(lo, hi));
  }

  /// A pack with a `visual` block (the new protocol) keeps its foot where it
  /// was let go, clamped to the perch. Only a legacy pack is pushed sideways
  /// out of the areas it avoids — that push is what made the new character
  /// spring away from the finger on release.
  bool get _stepsAside => _pack?.visual == null;

  /// [x] as the foot comes to rest on [spot].
  double _settle(PerchSpot spot, double x) {
    if (_stepsAside) return _clear(spot, x);
    final (lo, hi) = _range(spot);
    return x.clamp(lo, hi);
  }

  bool get _visible {
    final prefs = ref.read(petPrefsProvider);
    return _pack != null &&
        prefs.loaded &&
        prefs.enabled &&
        !prefs.hiddenAt(_now) &&
        !ref.read(uiModeProvider).web &&
        _spot != null &&
        !_covered;
  }

  PetScope get _scope => _spot?.kind == PerchKind.strip ? PetScope.focus : PetScope.global;

  // ── Play ───────────────────────────────────────────────────────────────────

  /// [prev] → [next]: arm what goes with the new state.
  void _onState(PetStateName? prev, PetStateName next) {
    if (!mounted || !_active) return;
    final pack = _pack;
    if (pack == null) return;
    if (next != PetStateName.idle) {
      _idleTimer?.cancel();
      _roamTimer?.cancel();
      if (_walking) {
        _roamed = _walkFrom + (_walkTo - _walkFrom) * _walk.value;
        _walk.stop();
        _walking = false;
      }
    }
    // Touching a sleeper only wakes it.
    if (next == PetStateName.sleeping || next == PetStateName.waking) _clearReaction();
    _enterState(pack, prev, next);
    setState(() {});
  }

  bool get _reduced => AppMotion.reduced(context);

  /// Starts the presentation for [next] coming from business state [prev]
  /// (null on first load / pack swap: no transition).
  void _enterState(PetPack pack, PetStateName? prev, PetStateName next) {
    _idleTimer?.cancel();
    _idleTimer = null;
    _variant = null;
    // Held: nothing runs; letting go resumes the latest business state.
    if (_dragging) {
      _baseGen++;
      _baseTimer?.cancel();
      _baseTimer = null;
      _pendingTransition = null;
      _base = null;
      return;
    }
    final from = prev?.name;
    final transition = from == null ? null : pack.transitionFor(from, next.name);
    final waitsAtBoundary = transition != null && (prev == PetStateName.thinking || prev == PetStateName.working);
    // Let the running loop reach its shared neutral pose; its own timer hands over.
    if (waitsAtBoundary && _baseTimer != null) {
      _pendingTransition = (from: from!, to: next.name, anim: transition);
      return;
    }
    _baseGen++;
    final gen = _baseGen;
    _baseTimer?.cancel();
    _baseTimer = null;
    _pendingTransition = null;
    _base = null;
    if (_reduced) {
      // Reduced motion: one static pose, no timers and no rotation.
      _base = next == PetStateName.idle ? null : pack.animFor(next, tier: _tier);
      return;
    }
    if (transition != null) {
      _playTransition(pack, transition, next, gen);
      return;
    }
    _startState(pack, next, gen);
  }

  void _armBaseTimer(int ms, int gen, VoidCallback then) {
    _baseTimer?.cancel();
    _baseTimer = Timer(Duration(milliseconds: ms < 1 ? 1 : ms), () {
      if (!mounted || gen != _baseGen) return;
      _baseTimer = null;
      then();
      // Timers only change presentation fields: rebuild so the sprite follows them.
      if (mounted) setState(() {});
    });
  }

  /// The running animation reached its end / loop boundary: a pending
  /// transition (if any) plays now, else [otherwise].
  void _continueBase(PetPack pack, int gen, VoidCallback otherwise) {
    if (!mounted || gen != _baseGen) return;
    final pending = _pendingTransition;
    if (pending != null) {
      _pendingTransition = null;
      _playTransition(pack, pending.anim, PetStateName.fromName(pending.to), gen);
      return;
    }
    otherwise();
  }

  void _playTransition(PetPack pack, String animName, PetStateName to, int gen) {
    final anim = pack.animations[animName];
    if (anim == null) {
      _startState(pack, to, gen);
      return;
    }
    _base = anim;
    _armBaseTimer(anim.durationMs, gen, () => _startState(pack, to, gen));
  }

  void _startState(PetPack pack, PetStateName state, int gen) {
    if (!mounted || gen != _baseGen) return;
    if (state == PetStateName.idle) {
      _base = null;
      _variant = null;
      _armIdle();
      return;
    }
    final primary = pack.animFor(state, tier: _tier);
    final sequence = pack.sequenceOf(state.name);
    if (sequence.isNotEmpty) {
      _startSequence(pack, state, sequence, 0, gen);
      return;
    }
    final bonus = pack.bonusOf(state);
    if (bonus != null && PetLayer.random.nextDouble() < bonus.chance) {
      final chosen = pack.animations[bonus.anims[PetLayer.random.nextInt(bonus.anims.length)]];
      if (chosen != null) {
        _base = chosen;
        // A one-shot state keeps the alternative it drew until it changes.
        if (!primary.loop) return;
        _armBaseTimer(pack.playOf(chosen), gen, () {
          _continueBase(pack, gen, () => _startMain(pack, state, gen, primary));
        });
        return;
      }
    }
    _startMain(pack, state, gen, primary);
  }

  void _startSequence(PetPack pack, PetStateName state, List<PetAnimation> sequence, int index, int gen) {
    final anim = sequence[index];
    _base = anim;
    if (index + 1 >= sequence.length) return; // holds its last frame
    _armBaseTimer(anim.durationMs, gen, () {
      _continueBase(pack, gen, () => _startSequence(pack, state, sequence, index + 1, gen));
    });
  }

  void _startMain(PetPack pack, PetStateName state, int gen, PetAnimation primary) {
    final pool = pack.rotationOf(state.name);
    if (pool != null && pool.anims.isNotEmpty) {
      _playRotation(pack, pool, gen, null);
      return;
    }
    _base = primary;
  }

  void _playRotation(PetPack pack, PetRotationPool pool, int gen, String? lastName) {
    final item = pool.pick(lastName, PetLayer.random);
    final anim = pack.animations[item.anim];
    if (anim == null) return;
    _base = anim;
    _armBaseTimer(anim.durationMs, gen, () {
      _continueBase(pack, gen, () => _playRotation(pack, pool, gen, anim.name));
    });
  }

  /// Idle: now and then an idle extra, now and then a walk. A pack whose
  /// `idlePool.continuous` is true instead loops its idle actions back to back,
  /// each full cycle handing over to the next (the V2 mascot's three idles).
  void _armIdle() {
    _idleTimer?.cancel();
    _roamTimer?.cancel();
    final pack = _pack;
    if (_reduced || pack == null) return;
    if (pack.idleContinuous && pack.idles.isNotEmpty) {
      final primary = pack.animFor(PetStateName.idle);
      _idleRotationLast = primary.name;
      _idleTimer = Timer(Duration(milliseconds: primary.durationMs), () => _idleLoopTick(pack));
    } else {
      _idleTimer = Timer(pack.idleEvery.draw(PetLayer.random.nextDouble()), _idleTick);
    }
    // A character that does not roam (a pack with a `visual` block that does
    // not ask for it) is never walked: it stays where it was put.
    if (pack.roamEnabled) _armRoam();
  }

  /// One idle cycle finished: hand over to another idle action, by weight,
  /// never the one that just played. Waits while something else has the pet.
  void _idleLoopTick(PetPack pack) {
    if (!mounted || !_active || _lastState != PetStateName.idle) return;
    if (_dragging || _reaction != null || _walking || !_visible) {
      _idleTimer = Timer(const Duration(milliseconds: 250), () {
        if (mounted) _idleLoopTick(pack);
      });
      return;
    }
    final pool = pack.idles;
    if (pool.isEmpty) return;
    var candidates = pool.where((e) => e.anim != _idleRotationLast).toList();
    if (candidates.isEmpty) candidates = pool.toList();
    final total = candidates.fold<double>(0, (sum, e) => sum + e.weight);
    if (total <= 0) return;
    var pick = PetLayer.random.nextDouble() * total;
    var chosen = candidates.last;
    for (final entry in candidates) {
      pick -= entry.weight;
      if (pick <= 0) {
        chosen = entry;
        break;
      }
    }
    final anim = pack.animations[chosen.anim];
    if (anim == null) return;
    setState(() => _variant = anim);
    _idleRotationLast = anim.name;
    final ms = chosen.ms > 0 ? chosen.ms : anim.durationMs;
    _idleTimer = Timer(Duration(milliseconds: ms), () => _idleLoopTick(pack));
  }

  void _armRoam() {
    _roamTimer?.cancel();
    _roamTimer = Timer(PetMetrics.roamEvery.draw(PetLayer.random.nextDouble()), _roam);
  }

  /// Plays one idle extra (weighted pick, for its ms), then back to idle.
  void _idleTick() {
    if (!mounted || !_active) return;
    final pack = _pack;
    if (pack == null || _lastState != PetStateName.idle) return;
    final pool = pack.idles;
    if (pool.isEmpty) return;
    if (_walking || _reaction != null || _dragging || !_visible) {
      _idleTimer = Timer(pack.idleEvery.draw(PetLayer.random.nextDouble()), _idleTick);
      return;
    }
    final total = pool.fold<double>(0, (sum, e) => sum + e.weight);
    var pick = PetLayer.random.nextDouble() * total;
    var chosen = pool.last;
    for (final entry in pool) {
      pick -= entry.weight;
      if (pick <= 0) {
        chosen = entry;
        break;
      }
    }
    final anim = pack.animations[chosen.anim];
    setState(() => _variant = anim);
    final ms = chosen.ms > 0 ? chosen.ms : (anim?.durationMs ?? 4800);
    _idleTimer = Timer(Duration(milliseconds: ms), () {
      if (!mounted) return;
      setState(() => _variant = null);
      _idleTimer = Timer(pack.idleEvery.draw(PetLayer.random.nextDouble()), _idleTick);
    });
  }

  bool get _typing {
    final focus = FocusManager.instance.primaryFocus;
    final ctx = focus?.context;
    if (ctx == null) return false;
    return ctx.widget is EditableText || ctx.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  /// Walks a little way along the perch (and back home the next time).
  void _roam() {
    if (!mounted || !_active) return;
    final spot = _spot;
    final pack = _pack;
    if (spot == null || pack == null || _lastState != PetStateName.idle) return;
    // Belt and braces: nothing arms this for a character that does not roam,
    // and nothing here moves one either.
    if (!pack.roamEnabled) {
      _roamTimer?.cancel();
      return;
    }
    final bubbleUp = ref.read(petScopedStateProvider(_scope)).bubble != null;
    if (_dragging || _reaction != null || _typing || (widget.scrolling?.value ?? false) || bubbleUp || !_visible) {
      _armRoam();
      return;
    }
    final home = ref.read(petPrefsProvider).position;
    final from = _roamed ?? home;
    final r = PetLayer.random;
    final to = _roamed != null
        ? home
        : (from +
                  (r.nextBool() ? 1 : -1) *
                      (PetMetrics.walkMin + r.nextDouble() * (PetMetrics.walkMax - PetMetrics.walkMin)))
              .clamp(0.0, 1.0);
    // Not into an area it keeps out of, not past the perch's ends.
    final (lo, hi) = _range(spot);
    final endX = _clear(spot, (to * spot.rect.width).clamp(lo, hi));
    final startX = _footX(spot);
    final distance = (endX - startX).abs();
    if (distance < 4) {
      _armRoam();
      return;
    }
    setState(() {
      _walkFrom = startX / spot.rect.width;
      _walkTo = endX / spot.rect.width;
      _walkRight = endX > startX;
      _walking = true;
      _variant = null;
    });
    _walk.duration = Duration(milliseconds: (distance / PetMetrics.walkSpeed * 1000).round());
    unawaited(_walk.forward(from: 0));
  }

  void _walked(AnimationStatus status) {
    if (status != AnimationStatus.completed || !_walking) return;
    final home = ref.read(petPrefsProvider).position;
    setState(() {
      _walking = false;
      _roamed = (_walkTo - home).abs() < 0.002 ? null : _walkTo;
    });
    if (_lastState == PetStateName.idle) _armRoam();
  }

  void _play(PetAnimation? anim) {
    final pack = _pack;
    if (anim == null || pack == null) return;
    _reactionTimer?.cancel();
    // A reaction takes the stage from idle's rotation until it is done.
    _idleTimer?.cancel();
    setState(() {
      _reaction = anim;
      _variant = null;
    });
    _reactionTimer = Timer(Duration(milliseconds: pack.playOf(anim)), () {
      if (!mounted) return;
      setState(() => _reaction = null);
      if (_lastState == PetStateName.idle && !_dragging) _armIdle();
    });
  }

  void _clearReaction() {
    _reactionTimer?.cancel();
    _reaction = null;
  }

  /// The drag pose for the side the gesture is going: a pack with `dragLeft` /
  /// `dragRight` clips picks by direction (null under the dead zone, so the
  /// pose showing at the start of the hold stays); an older pack keeps `drag`.
  PetAnimation? _dragAnimation(PetPack pack) {
    final left = pack.reaction('dragLeft');
    final right = pack.reaction('dragRight');
    if (left != null || right != null) {
      if (_dragDir < 0) return left ?? pack.reaction('drag');
      if (_dragDir > 0) return right ?? pack.reaction('drag');
      return null;
    }
    return pack.reaction('drag');
  }

  // ── Touch ──────────────────────────────────────────────────────────────────

  void _onTapUp(TapUpDetails details) {
    final pack = _pack;
    if (pack == null) return;
    ref.read(petInteractionProvider.notifier).touch();
    final pet = ref.read(petScopedStateProvider(_scope));
    // Asleep: the touch wakes it, no poke on top of the yawn.
    if (pet.state == PetStateName.sleeping || pet.state == PetStateName.waking) return;
    // Ringing: a tap goes to see what waits, like the bubble.
    if (pet.state == PetStateName.notification && pet.target != null) {
      HapticFeedback.selectionClick();
      final question = ref.read(petPendingProvider).where((p) => p.target == pet.target).firstOrNull?.question ?? false;
      widget.onReveal?.call(pet.target!, question ? PetBubbleKind.question : PetBubbleKind.approval);
      return;
    }
    final now = _now;
    _taps
      ..removeWhere((t) => now.difference(t) > PetMetrics.tickleWithin)
      ..add(now);
    if (_taps.length >= PetMetrics.annoyedTaps && pack.reactions.containsKey('annoyed')) {
      // Tapped through a whole tickle and on: that is enough.
      _taps.clear();
      HapticFeedback.heavyImpact();
      _play(pack.reactionOutOf('annoyed', PetLayer.random));
      return;
    }
    if (_taps.length >= PetMetrics.tickleTaps) {
      // Tapping on keeps the tickle going.
      HapticFeedback.lightImpact();
      _play(pack.reactionOutOf('tickle', PetLayer.random));
      return;
    }
    final tickling = _reaction;
    if (tickling != null && (pack.reactions['tickle']?.contains(tickling.name) ?? false)) {
      _play(pack.reactionOutOf('tickle', PetLayer.random));
      return;
    }
    HapticFeedback.selectionClick();
    final left = details.localPosition.dx < pack.anchorX * _scale;
    _play(pack.reactionOutOf(left ? 'tapLeft' : 'tapRight', PetLayer.random));
  }

  void _onDragStart(DragStartDetails details) {
    _note('panStart');
    final spot = _spot;
    if (spot == null) return;
    HapticFeedback.selectionClick();
    ref.read(petInteractionProvider.notifier).touch();
    _roamTimer?.cancel();
    _idleTimer?.cancel();
    // The state director waits while the pet is held; the release resumes it.
    _baseGen++;
    _baseTimer?.cancel();
    _baseTimer = null;
    _pendingTransition = null;
    _stateBeforeDrag = _lastState;
    _dragSum = 0;
    _dragDir = 0;
    _walk.stop();
    setState(() {
      _dragFoot = _footX(spot);
      _dragging = true;
      _walking = false;
      _roamed = null;
      _variant = null;
      _clearReaction();
      _lift = -PetMetrics.dragLift;
      _drop.value = 1;
    });
    // A fresh hold starts clean: only a cancel that happens from here on
    // counts against this drag.
    _dragCancelled = false;
  }

  void _onDragUpdate(DragUpdateDetails details) {
    _note('panUpdate');
    final spot = _spot;
    if (spot == null || !_dragging) return;
    final (lo, hi) = _range(spot);
    _dragSum += details.delta.dx;
    final pack = _pack;
    // A pack with left / right drag clips follows this gesture's cumulative
    // sideways travel (dead zone + hysteresis); an older one keeps one pose.
    final directed =
        pack != null && (pack.reactions.containsKey('dragLeft') || pack.reactions.containsKey('dragRight'));
    final dir = directed ? petDragDirection(_dragSum, _dragDir) : 0;
    setState(() {
      _dragDir = dir;
      _dragFoot = (_dragFoot + details.delta.dx).clamp(lo, hi);
      // Held up a little; pulling up lifts it further, with some give.
      _lift = (_lift + details.delta.dy * 0.4).clamp(-PetMetrics.dragLift * 4, -PetMetrics.dragLift * 0.5);
    });
  }

  /// Let go: it settles on the perch and the place is saved.
  void _onDragEnd([DragEndDetails? _]) {
    _note('panEnd');
    final spot = _spot;
    if (!_dragging || spot == null) return;
    // Where it comes to rest: out of any area it keeps out of (a legacy pack)
    // or right where it was let go (a new one).
    final x = _settle(spot, _dragFoot);
    setState(() {
      _dragging = false;
      _dropFrom = _lift;
      _lift = 0;
    });
    // Drawn from here on at the place being saved, until the save lands.
    _pendingShare = x / spot.rect.width;
    _settleDrop();
    _resumeAfterDrag();
    // Saved after the frame, not here: the system can still take this pointer
    // away (an edge gesture, palm rejection) between the pan's end and the
    // commit, and a drag that was cancelled must leave the saved position be.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final share = _pendingShare;
      if (_dragCancelled) {
        // Cancelled meanwhile: back to the last saved position, nothing stored.
        _pendingShare = null;
        return;
      }
      if (share == null) return;
      _pendingShare = null;
      unawaited(ref.read(petPrefsProvider.notifier).setPosition(share));
    });
  }

  /// The gesture was taken away — another recogniser won the arena, or the
  /// system cancelled the pointer. Nothing is saved, and the foot goes back to
  /// the last saved position.
  ///
  /// A pan that never started never gets here; when it does, [_dragging] is
  /// false and this returns without touching anything.
  void _onDragCancel() {
    _note('panCancel');
    if (!_dragging) return;
    setState(() {
      _dragging = false;
      _dropFrom = _lift;
      _lift = 0;
      _roamed = null;
    });
    _pendingShare = null;
    _settleDrop();
    _resumeAfterDrag();
  }

  /// Let go (or the gesture was taken away): hand the stage back to the
  /// business state that holds now — not the one the drag began in.
  void _resumeAfterDrag() {
    final pack = _pack;
    _dragSum = 0;
    _dragDir = 0;
    final prev = _stateBeforeDrag;
    _stateBeforeDrag = null;
    if (pack == null || !mounted) return;
    final next = _lastState ?? PetStateName.idle;
    _baseGen++;
    final gen = _baseGen;
    _baseTimer?.cancel();
    _baseTimer = null;
    _pendingTransition = null;
    _base = null;
    if (_reduced) {
      _base = next == PetStateName.idle ? null : pack.animFor(next, tier: _tier);
      setState(() {});
      return;
    }
    final transition = prev != null && prev != next ? pack.transitionFor(prev.name, next.name) : null;
    if (transition != null) {
      _playTransition(pack, transition, next, gen);
    } else {
      _startState(pack, next, gen);
    }
    setState(() {});
  }

  /// Lets it down from the held height.
  void _settleDrop() {
    final drop = AppMotion.of(context, AppMotion.standard);
    if (drop == Duration.zero) {
      _drop.value = 1;
    } else {
      _drop.duration = drop;
      unawaited(_drop.forward(from: 0));
    }
  }

  /// The system took the pointer away (an edge gesture, palm rejection). The
  /// shell gets it back at once, and the drag that was holding it is marked so
  /// a save already scheduled stands down.
  void _onPointerCancel(PointerCancelEvent event) {
    _note('pointerCancel');
    PetPointerClaims.instance.release(event.pointer);
    _dragCancelled = true;
  }

  Future<void> _menu() async {
    final pack = _pack;
    if (pack == null) return;
    ref.read(petInteractionProvider.notifier).touch();
    await showPetMenu(context, pack: pack);
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  /// [origin] moved so the canvas's top-left lands on a device pixel.
  Offset _snap(PerchSpot spot, Offset origin) {
    final dpr = _dpr;
    final global = _stageGlobal + spot.rect.topLeft + origin;
    final snapped = Offset((global.dx * dpr).roundToDouble() / dpr, (global.dy * dpr).roundToDouble() / dpr);
    return origin + (snapped - global);
  }

  @override
  Widget build(BuildContext context) {
    final pack = ref.watch(currentPetPackProvider);
    final prefs = ref.watch(petPrefsProvider);
    final pet = ref.watch(petScopedStateProvider(_scope));
    ref.watch(uiModeProvider.select((m) => m.web));
    // A new state (or the pack just arrived): arm what goes with it.
    _tier = pet.tier;
    if (pet.state != _lastState || !identical(pack, _statePack)) {
      final prev = identical(pack, _statePack) ? _lastState : null;
      _lastState = pet.state;
      _statePack = pack;
      final next = pet.state;
      WidgetsBinding.instance.addPostFrameCallback((_) => _onState(prev, next));
    }
    if (pack != null && !identical(pack, _pinned)) {
      _pinned = pack;
      PetSheets.instance.pin(pack, pack.animFor(PetStateName.idle));
      _ready = false;
    }
    _armUnhide(prefs);
    _schedulePoll();

    final spot = _spot;
    if (pack == null || spot == null) {
      _bodyFullyHidden = true;
      return const SizedBox.expand();
    }
    final s = _scale;
    final visible = _visible;
    final canvas = Size(pack.canvas.width * s, pack.canvas.height * s);
    final footX = _footX(spot);

    // Hop: from the old foot point to the new along an arc.
    final t = _hop.value;
    final eased = Curves.easeInOut.transform(t);
    final hop = _hopFrom * (1 - eased) + Offset(0, t < 1 ? -PetMetrics.hopHeight * 4 * t * (1 - t) : 0);
    final lift = _dragging ? _lift : _dropFrom * (1 - Curves.easeIn.transform(_drop.value));
    var origin = Offset(footX - pack.anchorX * s, -pack.baseline * s) + hop + Offset(0, lift);
    if (!_dragging && !_hop.isAnimating && !_walking && !_drop.isAnimating) origin = _snap(spot, origin);

    final anim = _dragging
        ? (_dragAnimation(pack) ?? _base ?? _variant ?? pack.animFor(pet.state, tier: pet.tier))
        : _reaction ?? (_walking ? pack.roam : null) ?? _base ?? _variant ?? pack.animFor(pet.state, tier: pet.tier);
    _anim = anim;
    final flip = _walking && pack.mirrorWalking(right: _walkRight);

    // Only the body takes touches: the animation's hit box, never below the
    // foot line (the capsule under it keeps its taps).
    final box = pack.hitBoxFor(anim);
    final mirrored = flip
        ? Rect.fromLTRB(2 * pack.anchorX - box.right, box.top, 2 * pack.anchorX - box.left, box.bottom)
        : box;
    final hitRect = Rect.fromLTRB(
      mirrored.left * s,
      mirrored.top * s,
      mirrored.right * s,
      math.min(mirrored.bottom, pack.baseline) * s,
    );
    final shown = visible && _ready;
    final fadeDuration = AppMotion.of(context, AppMotion.standard);
    // Resume before the first visible fade-in frame; a reversed fade keeps running.
    if (shown) _bodyFullyHidden = false;
    final pauseSprite = !visible && (_bodyFullyHidden || fadeDuration == Duration.zero);

    final body = CompositedTransformFollower(
      link: spot.link,
      showWhenUnlinked: false,
      offset: origin,
      child: IgnorePointer(
        ignoring: !shown,
        child: AnimatedOpacity(
          opacity: shown ? 1 : 0,
          duration: fadeDuration,
          curve: AppMotion.std,
          onEnd: () {
            // A show request may have arrived since the fade began.
            if (shown) return;
            // Zero-duration completion may happen while widgets are updating.
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted || (_visible && _ready) || _bodyFullyHidden) return;
              setState(() => _bodyFullyHidden = true);
            });
          },
          child: MediaQuery(
            // A drag starts after 6dp (the default slop is far more).
            data: MediaQuery.of(context)
                .copyWith(gestureSettings: const DeviceGestureSettings(touchSlop: PetMetrics.dragSlop / 2)),
            child: GestureDetector(
              // The pet follows the finger from where it went down.
              dragStartBehavior: DragStartBehavior.down,
              onTapUp: _onTapUp,
              onLongPress: _menu,
              onPanStart: _onDragStart,
              onPanUpdate: _onDragUpdate,
              onPanEnd: _onDragEnd,
              // A cancelled pan is not a release: it must never save a place.
              onPanCancel: _onDragCancel,
              child: Listener(
                // Only what the body hit reaches this: the canvas around it,
                // its transparent corners and the bubble stay unclaimed.
                behavior: HitTestBehavior.deferToChild,
                onPointerDown: (event) {
                  _note('pointerDown');
                  PetPointerClaims.instance.claim(event.pointer);
                },
                onPointerUp: (event) => PetPointerClaims.instance.release(event.pointer),
                onPointerCancel: _onPointerCancel,
                child: _HitRect(
                  rect: hitRect,
                  child: RepaintBoundary(
                    child: SizedBox.fromSize(
                      key: const ValueKey('pet-body'),
                      size: canvas,
                      child: PetSprite(
                        pack: pack,
                        anim: anim,
                        scale: s,
                        flip: flip,
                        paused: pauseSprite,
                        // Moving, or playing something over its idle: the
                        // breath holds still so the two never stack.
                        holdBreath:
                            _dragging ||
                            _drop.isAnimating ||
                            _hop.isAnimating ||
                            _walking ||
                            _reaction != null ||
                            _variant != null ||
                            _base != null,
                        onShown: () {
                          if (_ready) return;
                          // Shown during a frame: ready right after it.
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (mounted && !_ready) setState(() => _ready = true);
                          });
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final bubble = shown && !_dragging ? pet.bubble : null;
    const room = 160.0;
    // Over the head, and over what the state holds up (Deepy's 「!」, a
    // thought cloud): the higher of the body and the state's own art.
    final stateAnim = _base ?? _variant ?? pack.animFor(pet.state, tier: pet.tier);
    final headArt = math.min(pack.contentBox.top, stateAnim.box.top) * s;
    final bubbleBox = Size(math.max(0, _stage.width - 2 * PetMetrics.bubbleMargin), room);
    final centre = spot.rect.left + origin.dx + pack.anchorX * s - PetMetrics.bubbleMargin;
    final speech = TweenAnimationBuilder<double>(
      tween: Tween(end: headArt),
      duration: AppMotion.of(context, AppMotion.standard),
      curve: AppMotion.std,
      builder: (context, head, child) => CompositedTransformFollower(
        link: spot.link,
        showWhenUnlinked: false,
        offset: Offset(PetMetrics.bubbleMargin - spot.rect.left, origin.dy + head - PetBubbleMetrics.lift - room),
        child: child,
      ),
      child: SizedBox.fromSize(
        size: bubbleBox,
        child: CustomSingleChildLayout(
          delegate: _BubbleLayout(centre),
          child: PetBubbleSwitcher(
            child: bubble == null
                ? null
                : _Swipe(
                    key: ValueKey(bubble.id),
                    onSwipeUp: () => ref.read(petMoodProvider(PetScope.global).notifier).dismissBubble(bubble.id),
                    child: PetBubbleView(
                      bubble: bubble,
                      onTap: () {
                        ref.read(petMoodProvider(PetScope.global).notifier).dismissBubble(bubble.id);
                        widget.onReveal?.call(bubble.target, bubble.kind);
                      },
                    ),
                  ),
          ),
        ),
      ),
    );

    return Stack(clipBehavior: Clip.none, children: [body, speech]);
  }

  void _armUnhide(PetPrefs prefs) {
    _unhideTimer?.cancel();
    final until = prefs.hiddenUntil;
    if (until == null) return;
    final wait = until.difference(_now);
    if (wait.isNegative) return;
    _unhideTimer = Timer(wait + const Duration(milliseconds: 10), () {
      if (mounted) setState(() {});
    });
  }
}

/// Places the bubble over the pet's head, kept inside the page.
class _BubbleLayout extends SingleChildLayoutDelegate {
  _BubbleLayout(this.centre);

  /// The pet's centre, in the box's coordinates.
  final double centre;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size child) {
    final x = (centre - child.width / 2).clamp(0.0, math.max(0.0, size.width - child.width));
    return Offset(x.roundToDouble(), size.height - child.height);
  }

  @override
  bool shouldRelayout(_BubbleLayout old) => old.centre != centre;
}

/// An upward flick sends the bubble away without opening anything.
class _Swipe extends StatelessWidget {
  const _Swipe({super.key, required this.onSwipeUp, required this.child});

  final VoidCallback onSwipeUp;
  final Widget child;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onVerticalDragEnd: (d) {
      if ((d.primaryVelocity ?? 0) < -150) onSwipeUp();
    },
    child: child,
  );
}

/// Takes touches only inside [rect].
class _HitRect extends SingleChildRenderObjectWidget {
  const _HitRect({required this.rect, super.child});

  final Rect rect;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderHitRect(rect);

  @override
  void updateRenderObject(BuildContext context, _RenderHitRect renderObject) => renderObject.rect = rect;
}

class _RenderHitRect extends RenderProxyBox {
  _RenderHitRect(this.rect);

  Rect rect;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!rect.contains(position)) return false;
    result.add(BoxHitTestEntry(this, position));
    return true;
  }
}
