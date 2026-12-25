import 'dart:async';

import 'package:flutter/material.dart';
import '../security/crypto_service.dart';
import '../services/temp_files.dart';
import '../services/app_settings.dart';

/// Locks the vault after the app has been in the background for the "Lock
/// after leaving" time (Settings › Lock after leaving; 0 = immediately).
///
/// The time away is measured from timestamps, not only by a timer: Android
/// may freeze a cached app's timers, so every return to the app checks how
/// long it was gone and locks if that was too long.
///
/// System pickers, scanners, biometric prompts and share sheets
/// ([runWithPickerIgnore], [runWithShareSheet]) take the app to the
/// background too. Leaving for one of those does not count as leaving the
/// app, within limits:
/// * while one is open, the app locks only after the longer of the lock time
///   and the picker's grace ([pickerGrace], or [shareGrace] for share
///   sheets, where the user may well stay in the other app);
/// * once it has returned (its future completed) while the app is still in
///   the background, the user went somewhere else: the usual lock time
///   applies from when the app was left, with [pickerSettle] for the app's
///   own window to come back.
class AppLifecycleManager extends StatefulWidget {
  final Widget child;
  final VoidCallback onAppBackgrounded;

  /// Longest a picker, scanner or biometric prompt may keep the app in the
  /// background before it locks anyway (Home pressed inside the picker).
  static const pickerGrace = Duration(minutes: 3);

  /// Same for share sheets: the user may stay in the app shared to.
  static const shareGrace = Duration(minutes: 1);

  /// After a picker returned, how long the app's own window may take to come
  /// back before that counts as leaving (with "Immediately").
  static const pickerSettle = Duration(seconds: 2);

  /// The picker stays "active" this long after its future completes: the
  /// `resumed` lifecycle event arrives just after the result.
  static const pickerTail = Duration(milliseconds: 1200);

  /// Decrypted files younger than this survive the lock for this long, so an
  /// app opening a PDF we just handed it can still read it.
  static const tempFileGrace = Duration(seconds: 20);

  /// Grace of each picker in flight. Nested-safe: overlapping pickers and
  /// biometric prompts each hold their own entry.
  static final List<Duration> _activeGraces = [];

  /// Told when the last picker is done (see [pickerTail]).
  static final Set<VoidCallback> _pickerIdleListeners = {};

  static bool get isSystemPickerActive => _activeGraces.isNotEmpty;

  static Duration get _currentGrace =>
      _activeGraces.fold(Duration.zero, (a, b) => a > b ? a : b);

  /// Runs a system picker/intent [block] so that leaving for it does not
  /// lock the vault at once (see the class comment for the limits).
  static Future<T> runWithPickerIgnore<T>(
    Future<T> Function() block, {
    Duration grace = pickerGrace,
  }) async {
    _activeGraces.add(grace);
    try {
      return await block();
    } finally {
      Future<void>.delayed(pickerTail, () {
        _activeGraces.remove(grace);
        if (_activeGraces.isEmpty) {
          for (final listener in List.of(_pickerIdleListeners)) {
            listener();
          }
        }
      });
    }
  }

  /// [runWithPickerIgnore] for the system share sheet: the shorter
  /// [shareGrace], since the user can stay in the app they shared to.
  static Future<T> runWithShareSheet<T>(Future<T> Function() block) =>
      runWithPickerIgnore(block, grace: shareGrace);

  /// Tests: replaces the clock (time since some fixed start).
  @visibleForTesting
  static Duration Function()? debugClock;

  /// Tests: forgets pickers in flight.
  @visibleForTesting
  static void debugReset() {
    _activeGraces.clear();
    debugClock = null;
  }

  static final Stopwatch _monotonic = Stopwatch()..start();

  /// Now, on two clocks: the monotonic one cannot be set back, but on
  /// Android it stops while the phone sleeps; the wall clock keeps going.
  /// Time away is the larger of the two differences, so setting the clock
  /// back cannot shorten it below the monotonic one.
  static _Stamp _now() {
    final fake = debugClock;
    if (fake != null) return _Stamp(fake(), DateTime.utc(2000));
    return _Stamp(_monotonic.elapsed, DateTime.now());
  }

  const AppLifecycleManager({
    super.key,
    required this.child,
    required this.onAppBackgrounded,
  });

  @override
  State<AppLifecycleManager> createState() => _AppLifecycleManagerState();
}

class _Stamp {
  final Duration monotonic;
  final DateTime wall;
  const _Stamp(this.monotonic, this.wall);

  Duration since(_Stamp earlier) {
    final m = monotonic - earlier.monotonic;
    final w = wall.difference(earlier.wall);
    return w > m ? w : m;
  }
}

class _AppLifecycleManagerState extends State<AppLifecycleManager> with WidgetsBindingObserver {
  Timer? _lockTimer;
  Timer? _wipeTimer;

  /// When the app went to the background (first hidden/paused/detached since
  /// the last resumed); null while in the foreground.
  _Stamp? _awaySince;

  /// Grace of the picker that was open when the app left; null if none was.
  Duration? _awayGrace;

  /// When that picker returned while the app was still in the background.
  _Stamp? _pickerEndedAt;

  /// Already locked during this time away.
  bool _lockedThisAway = false;

  /// Bumped on every lifecycle event: async work started for an older one
  /// gives way.
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AppLifecycleManager._pickerIdleListeners.add(_onPickerIdle);
  }

  @override
  void dispose() {
    _lockTimer?.cancel();
    _wipeTimer?.cancel();
    AppLifecycleManager._pickerIdleListeners.remove(_onPickerIdle);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _lock() {
    _lockedThisAway = true;
    _lockTimer?.cancel();
    _lockTimer = null;
    CryptoService.wipeInMemoryKey();
    widget.onAppBackgrounded();
    // Decrypted copies go now, except ones just handed to another app,
    // which go a little later.
    TempFiles.wipe(olderThan: AppLifecycleManager.tempFileGrace);
    _wipeTimer?.cancel();
    _wipeTimer = Timer(AppLifecycleManager.tempFileGrace, () => TempFiles.wipe());
  }

  /// Time left before the vault must lock (zero or less: lock now).
  Duration _remaining(int timeoutSeconds, _Stamp now) {
    final since = _awaySince!;
    final away = now.since(since);
    final timeout = Duration(seconds: timeoutSeconds < 0 ? 0 : timeoutSeconds);
    final grace = _awayGrace;
    Duration limit;
    if (grace == null) {
      limit = timeout;
    } else {
      final cap = timeout > grace ? timeout : grace;
      final ended = _pickerEndedAt;
      if (ended == null) {
        limit = cap;
      } else {
        // The picker returned (offset from leaving) but the app did not.
        final endedAfter = away - now.since(ended);
        final settled = endedAfter + AppLifecycleManager.pickerSettle;
        final afterPicker = timeout > settled ? timeout : settled;
        limit = afterPicker < cap ? afterPicker : cap;
      }
    }
    return limit - away;
  }

  /// (Re)arms the lock timer for the current time away.
  Future<void> _reschedule() async {
    final gen = ++_generation;
    _lockTimer?.cancel();
    _lockTimer = null;
    final seconds = await AppSettings.getLockTimeoutSeconds();
    if (!mounted || gen != _generation || _awaySince == null || _lockedThisAway) return;
    final left = _remaining(seconds, AppLifecycleManager._now());
    if (left <= Duration.zero) {
      _lock();
    } else {
      _lockTimer = Timer(left, () {
        if (_awaySince != null && !_lockedThisAway) _lock();
      });
    }
  }

  void _onAway() {
    if (_awaySince == null) {
      _awaySince = AppLifecycleManager._now();
      _lockedThisAway = false;
      _pickerEndedAt = null;
      _awayGrace = AppLifecycleManager.isSystemPickerActive ? AppLifecycleManager._currentGrace : null;
    }
    _reschedule();
  }

  void _onPickerIdle() {
    if (_awaySince == null || _awayGrace == null || _pickerEndedAt != null) return;
    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) return;
    _pickerEndedAt = AppLifecycleManager._now();
    _reschedule();
  }

  Future<void> _onResumed() async {
    final gen = ++_generation;
    _lockTimer?.cancel();
    _lockTimer = null;
    if (_awaySince == null) return;
    final now = AppLifecycleManager._now();
    final seconds = _lockedThisAway ? 0 : await AppSettings.getLockTimeoutSeconds();
    // Left again meanwhile: that event's handling takes over.
    if (!mounted || gen != _generation) return;
    final lockNow = !_lockedThisAway && _remaining(seconds, now) <= Duration.zero;
    _awaySince = null;
    _awayGrace = null;
    _pickerEndedAt = null;
    if (lockNow) _lock();
    _lockedThisAway = false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        _onResumed();
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        _onAway();
      case AppLifecycleState.inactive:
        // Notification shade, app switcher, system dialogs: still visible.
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    return widget.child;
  }
}
