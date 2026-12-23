// System permissions by what they are for: first run's 「想让 DSH Go 帮你做哪些
// 事」 (lib/ui/onboarding/access_step.dart) and 设置 › 系统权限
// (lib/ui/settings/system_access_page.dart) read and open the same items here.
//
// Nothing here detects or opens anything on its own: the readings come from
// the channels the rest of the app already uses (runtime bridge for storage,
// battery and the makers' pages; notify, phone and pet overlay channels; the
// voice plugin), so a grant seen here is the grant the feature sees.
//
// feature → items (this phone's maker decides the last few):
//
//   读写手机里的文件  storage
//   桌宠与悬浮窗     overlay
//   手机操控        accessibility · notifications · popup (vivo, Xiaomi)
//   后台持续运行     notifications · battery · vendorBackground · autostart (vivo, Xiaomi)
//   语音输入        mic
//   回复提醒        notifications (HarmonyOS, which has no other way to them)

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pets/overlay_channel.dart';
import '../runtime/background_net.dart' show backgroundSettingsProvider;
import '../runtime/runtime_state.dart';
import '../ui/chat/voice/voice_bridge.dart' show VoicePermission;
import 'access_apply_state.dart';
import 'bounded_timeouts.dart';
import 'android_features.dart';
import 'notify_state.dart';
import 'phone_state.dart';
import 'voice_model_state.dart' show VoiceModelController, voiceModelDefaultBytes;
import 'voice_state.dart';

/// The offline voice model's download in MB as the voice settings show it,
/// said before it is chosen (the voice feature downloads it once the engine
/// is up).
final voiceModelApproxMb = (voiceModelDefaultBytes / 1000000).round();

/// First run's answer about voice input, which [VoiceModelController] picks
/// up: true when 语音输入 was picked (it starts the download once), false when
/// the page was confirmed without it, absent when the page was skipped.
const onboardingWantsVoiceKey = VoiceModelController.onboardingKey;

/// What a person picks on first run: things DSH Go does, not permission names.
/// What [os] offers is [accessFeaturesFor]'s, never all of these.
enum AccessFeature { files, pet, phone, background, voice, alerts, systemActions }

/// What first run and 系统权限 offer on [os], in their order. HarmonyOS and iOS
/// have only what works there: their files and windows over other apps aren't
/// reachable, and nothing keeps a turn running in the background (后台运行 says
/// so), which leaves notifications their own feature. HarmonyOS reaches the
/// phone only through 系统操作, which needs no permission of its own.
List<AccessFeature> accessFeaturesFor(String os) => switch (os) {
  'ohos' => const [AccessFeature.alerts, AccessFeature.systemActions, AccessFeature.voice],
  _ when androidSystemFeaturesOn(os) => const [
    AccessFeature.files,
    AccessFeature.pet,
    AccessFeature.phone,
    AccessFeature.background,
    AccessFeature.voice,
  ],
  _ => const [AccessFeature.alerts, AccessFeature.voice],
};

/// Whether 语音输入 on [os] means the offline model's download: HarmonyOS and
/// iOS use the system's recogniser and have no model.
bool accessVoiceDownloads(String os) => androidSystemFeaturesOn(os);

/// One system permission or maker's switch, in the order first run walks
/// them: the system's own dialogs first, then settings pages, the makers'
/// pages after the system's, and the floating window last (with
/// accessibility on, the pet needs no other permission).
enum AccessItem {
  mic,
  storage,
  notifications,
  battery,
  vendorBackground,
  autostart,
  accessibility,
  popup,
  overlay;

  /// A maker's own switch: no API reports it, so the person says it is set.
  bool get vendor => vendorWire != null;

  /// Its name for the native side (`VendorSettings.Switch`).
  String? get vendorWire => switch (this) {
    vendorBackground => 'background',
    autostart => 'autostart',
    popup => 'popup',
    _ => null,
  };

  /// Asked for on [os] with a system dialog: the answer is back when the call
  /// returns. HarmonyOS and iOS ask for notifications that way; Android's come
  /// with their channels, and this opens their settings page.
  bool dialogOn(String os) =>
      this == mic || this == storage || this == battery || (this == notifications && !androidSystemFeaturesOn(os));
}

/// Where an item stands.
enum AccessState {
  /// Detected on.
  on,

  /// Detected off.
  off,

  /// A maker's switch the person went to and says is set ([AccessItem.vendor]).
  visited,

  /// A maker's switch not visited yet.
  unknown,

  /// The phone could not confirm it (e.g. vivo's unverified floating window).
  /// Neither on nor off: shown as 「暂无法确认」.
  unconfirmed;

  /// Nothing left to do for it.
  bool get settled => this == on || this == visited;
}

/// The makers' own switches, by the native vendor key (`VendorSettings.kt`
/// holds their pages). Huawei and Honor keep start-up and background running
/// on one page; OPPO keeps everything on the app's details page; Samsung's
/// 「不受限制」 is the system's battery exemption.
const vendorSwitches = <String, List<AccessItem>>{
  'vivo': [AccessItem.vendorBackground, AccessItem.autostart, AccessItem.popup],
  'xiaomi': [AccessItem.vendorBackground, AccessItem.autostart, AccessItem.popup],
  'huawei': [AccessItem.vendorBackground],
  'honor': [AccessItem.vendorBackground],
  'oppo': [AccessItem.vendorBackground],
};

/// What [feature] needs on a phone of [vendor], in walk order.
List<AccessItem> accessItemsFor(AccessFeature feature, String? vendor) {
  final own = vendorSwitches[vendor] ?? const <AccessItem>[];
  final items = switch (feature) {
    AccessFeature.files => [AccessItem.storage],
    AccessFeature.pet => [AccessItem.overlay],
    AccessFeature.phone => [AccessItem.accessibility, AccessItem.notifications, AccessItem.popup],
    AccessFeature.background => [
      AccessItem.notifications,
      AccessItem.battery,
      AccessItem.vendorBackground,
      AccessItem.autostart,
    ],
    AccessFeature.voice => [AccessItem.mic],
    AccessFeature.alerts => [AccessItem.notifications],
    AccessFeature.systemActions => <AccessItem>[],
  };
  return [
    for (final item in AccessItem.values)
      if (items.contains(item) && (!item.vendor || own.contains(item))) item,
  ];
}

/// Everything [features] need, each item once, in walk order.
List<AccessItem> accessWalk(Iterable<AccessFeature> features, String? vendor) {
  final wanted = {for (final f in features) ...accessItemsFor(f, vendor)};
  return [
    for (final item in AccessItem.values)
      if (wanted.contains(item)) item,
  ];
}

/// What the phone says right now. A null grant: this phone can't tell (no
/// native side), and the item isn't offered.
class AccessReadings {
  const AccessReadings({
    this.vendor,
    this.appLabel,
    this.mic,
    this.storage,
    this.notifications,
    this.battery,
    this.accessibility,
    this.overlay,
    this.overlayBlocked = false,
    this.overlayUnknown = false,
    this.restricted,
    this.sdk,
    this.manufacturer,
    this.sideloaded,
    this.metered,
  });

  /// `vivo`, `xiaomi`, `huawei`, `honor`, `oppo`, `samsung`; null for the rest.
  final String? vendor;

  /// The app's name as system settings list it.
  final String? appLabel;
  final bool? mic;
  final bool? storage;
  final bool? notifications;
  final bool? battery;
  final bool? accessibility;

  /// The pet can be drawn over other apps (the permission, or accessibility).
  final bool? overlay;

  /// The system says the overlay is allowed but the window was refused: a
  /// maker's own floating-window switch (vivo), on the app's details page.
  final bool overlayBlocked;

  /// The native side reports UNKNOWN (vivo iQOO builds cannot confirm the
  /// window without opening it). Shown as 「暂无法确认」, never as on or off.
  final bool overlayUnknown;

  final RestrictedSettingsState? restricted;
  final int? sdk;
  final String? manufacturer;
  final bool? sideloaded;

  /// On mobile data (a download costs the person).
  final bool? metered;

  bool? granted(AccessItem item) => switch (item) {
    AccessItem.mic => mic,
    AccessItem.storage => storage,
    AccessItem.notifications => notifications,
    AccessItem.battery => battery,
    AccessItem.accessibility => accessibility,
    AccessItem.overlay => overlayUnknown ? null : overlay,
    AccessItem.vendorBackground || AccessItem.autostart || AccessItem.popup => null,
  };

  /// Android's 「受限制的设置」 may stand in front of the accessibility switch.
  bool get mayNeedRestricted =>
      PhoneDevice(sdkInt: sdk, sideloaded: sideloaded, restricted: restricted).mayNeedRestrictedSettings;
}

/// [item]'s state from [readings]; null when this phone can't tell (the
/// item is left out). A maker's switch is [AccessState.visited] once the
/// person said so, whatever the phone.
AccessState? accessStateOf(AccessItem item, AccessReadings readings, Set<AccessItem> visited) {
  if (item.vendor) return visited.contains(item) ? AccessState.visited : AccessState.unknown;
  if (item == AccessItem.overlay && readings.overlayUnknown) return AccessState.unconfirmed;
  return switch (readings.granted(item)) {
    true => AccessState.on,
    false => AccessState.off,
    null => null,
  };
}

/// The step of 「先允许受限制的设置」 the accessibility page is on, 1-based
/// (1 tap the greyed switch once, 2 allow it on App info, 3 turn it on);
/// null when nothing stands in front of the switch.
///
/// Read from the system when it says ([state]); otherwise, on a phone where
/// it may apply, only after a trip to Accessibility came back without the
/// switch on ([tried]) — that trip was step 1.
int? restrictedStep({
  required RestrictedSettingsState? state,
  required bool mayNeed,
  required bool tried,
  required bool wasRestricted,
  required bool appInfoVisited,
}) => switch (state) {
  RestrictedSettingsState.guarded => 1,
  RestrictedSettingsState.acknowledged => 2,
  RestrictedSettingsState.clear => wasRestricted ? 3 : null,
  null => !mayNeed || !tried ? null : (appInfoVisited ? 3 : 2),
};

// ── Reading and opening ─────────────────────────────────────────────────────

/// Reads every item and opens where each is turned on.
abstract class AccessDriver {
  Future<AccessReadings> read();

  /// The system dialog for [item], else its settings page; [again] after a
  /// denial goes to the page a dialog can no longer be raised from. False
  /// when nothing opened.
  Future<bool> open(AccessItem item, {bool again = false});

  /// This app's system info page (「允许受限制的设置」).
  Future<bool> openAppInfo();
}

/// The real phone: the same channels the features use.
class SystemAccessDriver implements AccessDriver {
  SystemAccessDriver(this.ref);

  final Ref ref;

  static const _voice = MethodChannel('dsh/voice');

  /// Permission reads must never hold up the walk or the summary. A timeout is
  /// "unknown" (null), never an error or an off state.
  static const readTimeout = Duration(milliseconds: 2200);

  /// An interactive trip to a system dialog/page may legitimately stay open
  /// for a while; the bound only stops a never-returning call from hanging.
  static const openTimeout = Duration(minutes: 5);

  static Future<T?> _safe<T>(Future<T?> Function() read, {Duration timeout = readTimeout}) async {
    try {
      return await read().timeout(timeout);
    } catch (_) {
      // No native side (tests, desktop), timed out, or it failed: unknown.
      return null;
    }
  }

  Future<bool?> _readMic() => _safe(
    () async => switch (await _voice.invokeMethod<String>('permission')) {
      'granted' => true,
      'denied' => false,
      _ => null,
    },
  );

  Future<bool?> _readNotifications() => _safe(() async {
    final s = await ref.read(notifyChannelProvider).status();
    return s.native ? s.enabled : null;
  });

  @override
  Future<AccessReadings> read() async {
    // Only what [accessFeaturesFor] offers there: the runtime's storage and
    // battery answers on HarmonyOS and iOS aren't readings (always not granted,
    // an error) and the rest has no native side. Unread, none can show as off.
    if (!androidSystemFeaturesOn(ref.read(operatingSystemProvider))) {
      final mic = _readMic();
      final notify = _readNotifications();
      final readings = AccessReadings(mic: await mic, notifications: await notify);
      ref.invalidate(notifySystemStatusProvider);
      return readings;
    }
    final bridge = ref.read(runtimeBridgeProvider);
    final phone = ref.read(phoneProvider.notifier);
    final pet = ref.read(petOverlayProvider.notifier);
    final info = _safe(() => ref.read(backgroundSettingsProvider.future));
    final mic = _readMic();
    final storage = _safe(() async => (await bridge.storageStatus()).granted);
    final notify = _readNotifications();
    final battery = _safe(bridge.batteryExempt);
    final metered = _safe(bridge.networkMetered);
    final phoneRead = _safe(() async {
      await phone.refreshStatus();
      return true;
    });
    final overlay = _safe(pet.refresh);
    await phoneRead;
    final status = ref.read(phoneProvider).status;
    final petStatus = await overlay;
    final settings = await info;
    // Keep the pages that show the same facts in step.
    ref.invalidate(batteryExemptProvider);
    ref.invalidate(notifySystemStatusProvider);
    return AccessReadings(
      vendor: settings?.vendor,
      appLabel: settings?.label,
      mic: await mic,
      storage: await storage,
      notifications: await notify,
      battery: await battery,
      accessibility: status.ready ? status.a11y.enabled : null,
      overlay: petStatus == null || !petStatus.native
          ? null
          : (petStatus.permission == PetOverlayPermission.unknown ? null : petStatus.permission.usable),
      overlayUnknown: petStatus != null && petStatus.native && petStatus.permission == PetOverlayPermission.unknown,
      overlayBlocked: petStatus?.permission == PetOverlayPermission.blocked,
      restricted: status.device.restricted,
      sdk: status.device.sdkInt ?? (petStatus?.sdk == 0 ? null : petStatus?.sdk),
      manufacturer: status.device.manufacturer,
      sideloaded: status.device.sideloaded,
      metered: await metered,
    );
  }

  @override
  Future<bool> open(AccessItem item, {bool again = false}) async {
    final bridge = ref.read(runtimeBridgeProvider);
    final opened = await _safe<bool>(() async {
      switch (item) {
        case AccessItem.mic:
          final voice = ref.read(voiceBridgeProvider);
          // Denied for good: only the app's permission page can turn it on.
          if (await voice.requestPermission() == VoicePermission.blocked) await voice.openSettings();
          return true;
        case AccessItem.storage:
          final access = await bridge.requestStorage();
          if (access.granted) return true;
          // The device ignores legacy storage: 「所有文件访问」 is the way.
          if (access.permission && !access.legacy) return bridge.openAllFilesAccess();
          // Denied again: the dialog won't come back, the app's page will.
          if (again) return ref.read(phoneProvider.notifier).openAppDetails();
          return true;
        case AccessItem.notifications:
          final notify = ref.read(notifyChannelProvider);
          if (again || androidSystemFeaturesOn(ref.read(operatingSystemProvider))) return notify.openSettings();
          // The system's dialog; refused, the step says so and 重试 comes back
          // here with [again], for the settings a dialog can no longer reach.
          await notify.requestPermission();
          return true;
        case AccessItem.battery:
          return await bridge.requestBatteryExempt() ?? false;
        case AccessItem.vendorBackground || AccessItem.autostart || AccessItem.popup:
          return await bridge.openVendorSettings(item.vendorWire!) != null;
        case AccessItem.accessibility:
          return ref.read(phoneProvider.notifier).openAccessibilitySettings();
        case AccessItem.overlay:
          // On with it: the pet is what the permission is for. A vivo switch the
          // system doesn't report opens the app's page instead.
          await ref.read(petOverlayProvider.notifier).turnOn();
          return true;
      }
    }, timeout: openTimeout);
    return opened ?? false;
  }

  @override
  Future<bool> openAppInfo() async =>
      await _safe(ref.read(phoneProvider.notifier).openAppDetails, timeout: openTimeout) ?? false;
}

final accessDriverProvider = Provider<AccessDriver>((ref) => SystemAccessDriver(ref));

/// The latest readings; [AccessReadingsController.refresh] reads again (on
/// coming back from system settings).
final accessReadingsProvider = AsyncNotifierProvider<AccessReadingsController, AccessReadings>(
  AccessReadingsController.new,
);

class AccessReadingsController extends AsyncNotifier<AccessReadings> {
  Future<AccessReadings>? _inFlight;
  int _ticket = 0;
  final _timeouts = BoundedTimeouts();

  @override
  Future<AccessReadings> build() async {
    ref.onDispose(_timeouts.cancelAll);
    try {
      return await _timeouts.run(
        () => ref.read(accessDriverProvider).read(),
        SystemAccessDriver.readTimeout,
        () => throw TimeoutException('access_read'),
      );
    } catch (_) {
      // Unknown, not off: the walk and summary can still go on.
      return const AccessReadings();
    }
  }

  /// Reads again, keeping the last readings on screen meanwhile. Bounded by
  /// [SystemAccessDriver.readTimeout]; a timeout degrades to the last known
  /// readings (or all unknown), and an older reply cannot overwrite a newer one.
  Future<AccessReadings> refresh() {
    final active = _inFlight;
    if (active != null) return active;
    final ticket = ++_ticket;
    late final Future<AccessReadings> run;
    run = () async {
      AccessReadings? readings;
      try {
        readings = await _timeouts.run(
          () => ref.read(accessDriverProvider).read(),
          SystemAccessDriver.readTimeout,
          () => throw TimeoutException('access_read'),
        );
      } catch (_) {
        // A failed read is unknown, never the previous off state: the UI must
        // not tell the person a permission is off when the phone did not answer.
        if (ref.mounted && ticket == _ticket) state = const AsyncData(AccessReadings());
        return const AccessReadings();
      }
      final settled = readings ?? const AccessReadings();
      if (ref.mounted && ticket == _ticket) state = AsyncData(settled);
      return settled;
    }();
    _inFlight = run;
    unawaited(
      run.whenComplete(() {
        if (identical(_inFlight, run)) _inFlight = null;
      }),
    );
    return run;
  }
}

/// The makers' switches the person went to and said are set: no API reports
/// them, so this is the only record (`system_access_visited`).
final accessVisitedProvider = NotifierProvider<AccessVisitedController, Set<AccessItem>>(AccessVisitedController.new);

class AccessVisitedController extends Notifier<Set<AccessItem>> {
  static const prefsKey = 'system_access_visited';

  @override
  Set<AccessItem> build() {
    unawaited(_load());
    return const {};
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final names = prefs.getStringList(prefsKey) ?? const [];
      if (!ref.mounted) return;
      state = {...state, for (final n in names) ?AccessItem.values.asNameMap()[n]};
    } catch (_) {}
  }

  Future<void> mark(AccessItem item) async {
    if (state.contains(item)) return;
    state = {...state, item};
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(prefsKey, [for (final i in state) i.name]);
    } catch (_) {}
  }
}

// ── First run ───────────────────────────────────────────────────────────────

/// First run's picks while it walks them (`onboarding_access`), so a launch
/// after the app was killed in system settings comes back to the same walk.
class AccessSetup {
  const AccessSetup({
    this.loaded = false,
    this.features,
    this.skipped = const {},
    this.persistError,
    this.selectionCleanupPending = false,
  });

  final bool loaded;

  /// Picked, and being walked; null before the pick (or after a skip).
  final Set<AccessFeature>? features;

  /// Items passed over with 「跳过」.
  final Set<AccessItem> skipped;

  /// Safe error code for the last unconfirmed selection persistence attempt
  /// (null after verified save). UI surfaces an honest retry notice from this.
  final String? persistError;
  final bool selectionCleanupPending;
}

final accessSetupProvider = NotifierProvider<AccessSetupController, AccessSetup>(AccessSetupController.new);

class AccessSetupController extends Notifier<AccessSetup> {
  static const prefsKey = 'onboarding_access';

  bool _finishRequested = false;
  Future<void>? _finishRun;

  /// Single serial queue for ALL onboarding selection loads/writes/removes.
  /// Underlying platform Futures are awaited to settle inside the queue task;
  /// caller futures are bounded by separate timers so timeouts never release
  /// the persistence queue early.
  final AccessSerialExecutor _selectionOwner = AccessSerialExecutor();
  final Set<Timer> _selectionTimers = <Timer>{};
  final Set<Completer<bool>> _pendingSelectionCallers = <Completer<bool>>{};

  @override
  AccessSetup build() {
    ref.onDispose(() {
      for (final timer in _selectionTimers) {
        timer.cancel();
      }
      _selectionTimers.clear();
      for (final c in _pendingSelectionCallers) {
        if (!c.isCompleted) c.complete(false);
      }
      _pendingSelectionCallers.clear();
    });
    unawaited(_enqueueSelectionTask((_) => _loadBody()).catchError((Object _, StackTrace stack) => false));
    return const AccessSetup();
  }

  Future<bool> _enqueueSelectionTask(Future<bool> Function(bool Function() timedOut) body) async {
    final caller = Completer<bool>();
    _pendingSelectionCallers.add(caller);
    var callerTimedOut = false;
    late final Timer timer;
    timer = Timer(AccessApplyController.writeTimeout, () {
      callerTimedOut = true;
      _selectionTimers.remove(timer);
      if (!caller.isCompleted) caller.complete(false);
    });
    _selectionTimers.add(timer);

    final task = _selectionOwner.enqueue(() async {
      try {
        // A task that timed out while queued behind an unsettled write NEVER
        // starts its platform write later (no stale overwrite after timeout).
        if (callerTimedOut || !ref.mounted) {
          if (!caller.isCompleted) caller.complete(false);
          return;
        }
        final ok = await body(() => callerTimedOut);
        if (!caller.isCompleted) caller.complete(ok);
      } catch (_) {
        if (ref.mounted) {
          state = AccessSetup(
            loaded: true,
            features: state.features,
            skipped: state.skipped,
            persistError: 'selection_persist_exception',
          );
        }
        if (!caller.isCompleted) caller.complete(false);
      } finally {
        timer.cancel();
        _selectionTimers.remove(timer);
        _pendingSelectionCallers.remove(caller);
      }
    });
    unawaited(task.catchError((Object _, StackTrace stack) {}));
    return caller.future;
  }

  static String? _encodeSelection(Set<AccessFeature>? features, Set<AccessItem> skipped) {
    if (features == null) return null;
    return jsonEncode({
      'features': [for (final f in features) f.name],
      'skipped': [for (final i in skipped) i.name],
    });
  }

  static AccessSetup _decodeSelectionRaw(String raw) {
    final map = jsonDecode(raw);
    if (map is! Map) throw const FormatException('onboarding_access root');
    Set<T> names<T extends Enum>(Object? list, List<T> values) => {
      if (list is List)
        for (final n in list) ?values.asNameMap()[n],
    };
    return AccessSetup(
      loaded: true,
      features: names(map['features'], AccessFeature.values),
      skipped: names(map['skipped'], AccessItem.values),
    );
  }

  AccessSetup _decodeOrFallback(String? raw, AccessSetup fallback) {
    if (raw == null) return const AccessSetup(loaded: true);
    try {
      return _decodeSelectionRaw(raw);
    } catch (_) {
      return fallback;
    }
  }

  Future<bool> _loadBody() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final record = await PrefsAccessApplyStore().readRecord().timeout(
        const Duration(seconds: 4),
        onTimeout: () => const JournalRecord.timeout(),
      );
      if (record.status == JournalRecordStatus.valid) {
        // Valid persisted batch owns the step; only drop duplicate selection
        // after verified removal.
        await prefs.reload();
        if (prefs.containsKey(prefsKey)) {
          final removed = await prefs.remove(prefsKey).catchError((Object _) => false);
          await prefs.reload();
          final after = prefs.getString(prefsKey);
          if (!removed || after != null || prefs.containsKey(prefsKey)) {
            if (!ref.mounted) return false;
            state = AccessSetup(
              loaded: true,
              features: after == null ? null : _decodeSelectionRaw(after).features,
              skipped: after == null ? const {} : _decodeSelectionRaw(after).skipped,
              persistError: 'selection_remove_unconfirmed',
            );
            return false;
          }
        }
        if (ref.mounted) state = const AccessSetup(loaded: true);
        return true;
      }
      // Missing / corrupt / unreadable Journal: never touch active Journal and
      // keep original onboarding selection.
      await prefs.reload();
      final raw = prefs.getString(prefsKey);
      if (!ref.mounted) return false;
      state = raw == null ? const AccessSetup(loaded: true) : _decodeSelectionRaw(raw);
      return true;
    } catch (_) {
      if (ref.mounted) {
        state = const AccessSetup(loaded: true, persistError: 'selection_load_failed');
      }
      return false;
    }
  }

  /// Runs on `_selectionOwner`. Computes target from freshly reloaded backend
  /// state, checks setString/remove bool, reloads backend and compares exact raw
  /// (or confirmed absence). Never mutates `state` to an unverified target.
  Future<bool> _persistSelectionBody({
    required AccessSetup Function(AccessSetup current) buildNext,
    required bool Function() timedOut,
    bool writeVoiceFlag = false,
    bool keepMemoryOnRemoveSuccess = false,
  }) async {
    final SharedPreferences prefs;
    try {
      prefs = await SharedPreferences.getInstance();
      await prefs.reload();
    } catch (_) {
      if (ref.mounted) {
        state = AccessSetup(
          loaded: true,
          features: state.features,
          skipped: state.skipped,
          persistError: 'selection_read_failed',
        );
      }
      return false;
    }
    final memoryBefore = state;
    String? beforeRaw;
    try {
      beforeRaw = prefs.getString(prefsKey);
    } catch (_) {
      if (ref.mounted) {
        state = AccessSetup(
          loaded: true,
          features: state.features,
          skipped: state.skipped,
          persistError: 'selection_read_failed',
        );
      }
      return false;
    }
    final current = _decodeOrFallback(beforeRaw, memoryBefore);
    final next = buildNext(current);
    // When features==null the storage contract is key removal, so skipped must
    // also be empty in memory to match an absent key.
    final normalizedNext = AccessSetup(
      loaded: true,
      features: next.features == null ? null : {...next.features!},
      skipped: next.features == null ? const {} : {...next.skipped},
    );
    final targetRaw = _encodeSelection(normalizedNext.features, normalizedNext.skipped);

    bool ok = false;
    var threw = false;
    try {
      ok = targetRaw == null ? await prefs.remove(prefsKey) : await prefs.setString(prefsKey, targetRaw);
    } catch (_) {
      threw = true;
      ok = false;
    }

    var reloadOk = true;
    String? afterRaw;
    var absentAfter = false;
    try {
      await prefs.reload();
      afterRaw = prefs.getString(prefsKey);
      absentAfter = !prefs.containsKey(prefsKey);
    } catch (_) {
      reloadOk = false;
    }

    final actualFromBackend = reloadOk ? _decodeOrFallback(afterRaw, memoryBefore) : memoryBefore;
    if (!ref.mounted) return false;

    if (timedOut()) {
      // Caller already got bounded timeout: never apply unverified target over
      // actual backend; display what is actually persisted with timeout code.
      state = AccessSetup(
        loaded: true,
        features: actualFromBackend.features,
        skipped: actualFromBackend.skipped,
        persistError: 'selection_save_timeout',
        selectionCleanupPending: targetRaw == null,
      );
      return false;
    }

    final verified =
        ok && !threw && reloadOk && (targetRaw != null ? afterRaw == targetRaw : (afterRaw == null && absentAfter));

    if (verified) {
      if (targetRaw == null && keepMemoryOnRemoveSuccess) {
        state = AccessSetup(
          loaded: true,
          features: memoryBefore.features,
          skipped: memoryBefore.skipped,
          selectionCleanupPending: false,
        );
      } else {
        state = normalizedNext;
      }
      if (writeVoiceFlag) {
        try {
          final os = ref.read(operatingSystemProvider);
          final voiceWants = normalizedNext.features!.contains(AccessFeature.voice) && accessVoiceDownloads(os);
          final voiceOk = await prefs.setBool(onboardingWantsVoiceKey, voiceWants);
          await prefs.reload();
          if (!voiceOk || prefs.getBool(onboardingWantsVoiceKey) != voiceWants) {
            if (ref.mounted) {
              state = AccessSetup(
                loaded: true,
                features: state.features,
                skipped: state.skipped,
                persistError: 'selection_voice_pref_unconfirmed',
              );
            }
          }
        } catch (_) {
          if (ref.mounted) {
            state = AccessSetup(
              loaded: true,
              features: state.features,
              skipped: state.skipped,
              persistError: 'selection_voice_pref_unconfirmed',
            );
          }
        }
      }
      return ref.mounted;
    }

    final reason = threw
        ? 'selection_save_exception'
        : !reloadOk
        ? 'selection_readback_unconfirmed'
        : (targetRaw == null
              ? (ok ? 'selection_remove_unconfirmed' : 'selection_remove_false')
              : (ok ? 'selection_readback_mismatch' : 'selection_save_false'));
    // Restore state to ACTUAL backend content so memory, raw prefs and UI agree.
    state = AccessSetup(
      loaded: true,
      features: actualFromBackend.features,
      skipped: actualFromBackend.skipped,
      persistError: reason,
      selectionCleanupPending: targetRaw == null,
    );
    return false;
  }

  /// 「开启所选」: serialized and verified before memory/UI shows the new pick.
  Future<void> choose(Set<AccessFeature> features, {PhoneConfirmMode? phoneMode}) async {
    final saved = await _enqueueSelectionTask(
      (timedOut) => _persistSelectionBody(
        buildNext: (_) => AccessSetup(loaded: true, features: {...features}),
        timedOut: timedOut,
        writeVoiceFlag: true,
      ),
    );
    if (saved && phoneMode != null && features.contains(AccessFeature.phone) && ref.mounted) {
      try {
        await ref.read(phoneProvider.notifier).chooseConfirmMode(phoneMode);
      } catch (_) {
        // Kept pending for policy read retry.
      }
    }
  }

  Future<void> skip(AccessItem item) async {
    await _enqueueSelectionTask(
      (timedOut) => _persistSelectionBody(
        buildNext: (current) => AccessSetup(
          loaded: true,
          features: current.features == null ? null : {...current.features!},
          skipped: {...current.skipped, item},
        ),
        timedOut: timedOut,
      ),
    );
  }

  /// The step is over: verifies remove() bool and backend absence before
  /// reporting cleared; on failure restores memory to actual persisted choice.
  Future<void> clear() async {
    await _enqueueSelectionTask(
      (timedOut) => _persistSelectionBody(buildNext: (_) => const AccessSetup(loaded: true), timedOut: timedOut),
    );
  }

  /// Retries ONLY a previously unconfirmed post-acceptance selection removal;
  /// never creates or restarts a batch.
  Future<void> retryPendingSelectionCleanup() async {
    if (!state.selectionCleanupPending) return;
    await _enqueueSelectionTask(
      (timedOut) => _persistSelectionBody(
        buildNext: (_) => const AccessSetup(loaded: true),
        timedOut: timedOut,
        keepMemoryOnRemoveSuccess: true,
      ),
    );
  }

  /// 「继续」 on the summary: accepted synchronously and the batch runs in the
  /// background. Navigation never awaits this.
  void beginFinish() {
    if (_finishRequested) return;
    _finishRequested = true;
    final features = {...?state.features};
    final skipped = {...state.skipped};
    final apply = ref.read(accessApplyProvider.notifier);
    final AccessApplyAcceptance acceptance;
    try {
      acceptance = apply.begin(features: features, skipped: skipped);
    } catch (error) {
      _finishRequested = false;
      rethrow;
    }
    final run = _afterAccepted(acceptance);
    _finishRun = run;
    unawaited(
      run.whenComplete(() {
        if (identical(_finishRun, run)) _finishRun = null;
      }),
    );
  }

  /// Compatibility for direct callers/tests: accepts like the page and waits
  /// for the background batch to settle (navigation itself never awaits this).
  Future<void> finish() async {
    if (_finishRequested && state.selectionCleanupPending) {
      await retryPendingSelectionCleanup();
      return;
    }
    beginFinish();
    final run = _finishRun;
    if (run != null) await run.catchError((Object _) {});
    final journal = ref.read(accessApplyProvider).journal;
    if (journal == null) return;
    await ref.read(accessApplyProvider.notifier).whenIdle(journal.operationId);
  }

  Future<void> _afterAccepted(AccessApplyAcceptance acceptance) async {
    final durable = await acceptance.durable;
    if (!durable || !ref.mounted) {
      _finishRequested = false;
      return;
    }
    // Original selection stays until Journal write confirmed durable. Only
    // remove it when platform remove() AND backend readback confirm absence.
    await _enqueueSelectionTask(
      (timedOut) => _persistSelectionBody(
        buildNext: (_) => const AccessSetup(loaded: true),
        timedOut: timedOut,
        keepMemoryOnRemoveSuccess: true,
      ),
    );
    // Memory keeps `features` so a still-mounted page never flashes back to
    // the picker while the accepted Journal owns background execution.
  }

  /// Runs the picked settings now (tests and programmatic callers).
  Future<void> apply(AccessReadings readings) async {
    final features = state.features ?? const <AccessFeature>{};
    if (features.isEmpty) return;
    final apply = ref.read(accessApplyProvider.notifier);
    final acceptance = apply.begin(features: features, skipped: state.skipped, readings: readings);
    await acceptance.durable;
    await apply.whenIdle(acceptance.journal.operationId);
  }
}
