import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vauleto/lifecycle/app_lifecycle_manager.dart';

/// Android's sequences, as Flutter reports them.
const _leave = [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused];
const _comeBack = [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed];

void main() {
  late Duration clock;
  late int locks;

  Future<void> start(WidgetTester tester, int timeoutSeconds) async {
    SharedPreferences.setMockInitialValues({'lock_timeout_seconds': timeoutSeconds});
    AppLifecycleManager.debugReset();
    clock = Duration.zero;
    locks = 0;
    AppLifecycleManager.debugClock = () => clock;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(AppLifecycleManager(
      onAppBackgrounded: () => locks++,
      child: const SizedBox(),
    ));
  }

  Future<void> send(WidgetTester tester, List<AppLifecycleState> states) async {
    for (final s in states) {
      tester.binding.handleAppLifecycleStateChanged(s);
      await tester.pump();
    }
  }

  /// Time passes. [frozen]: Android froze the app, so Dart timers do not run.
  Future<void> wait(WidgetTester tester, Duration d, {bool frozen = false}) async {
    clock += d;
    if (!frozen) await tester.pump(d);
  }

  tearDown(AppLifecycleManager.debugReset);

  group('without a picker', () {
    testWidgets('Immediately locks on leaving', (tester) async {
      await start(tester, 0);
      await send(tester, _leave);
      expect(locks, 1);
      await send(tester, _comeBack);
      expect(locks, 1);
    });

    testWidgets('inactive alone (notification shade) does not lock', (tester) async {
      await start(tester, 0);
      await send(tester, [AppLifecycleState.inactive, AppLifecycleState.resumed]);
      expect(locks, 0);
    });

    testWidgets('timer locks after the timeout while away', (tester) async {
      await start(tester, 30);
      await send(tester, _leave);
      await wait(tester, const Duration(seconds: 29));
      expect(locks, 0);
      await wait(tester, const Duration(seconds: 2));
      expect(locks, 1);
      await send(tester, _comeBack);
      expect(locks, 1);
    });

    testWidgets('coming back within the timeout keeps it unlocked', (tester) async {
      await start(tester, 30);
      await send(tester, _leave);
      await wait(tester, const Duration(seconds: 10));
      await send(tester, _comeBack);
      await wait(tester, const Duration(minutes: 5));
      expect(locks, 0);
    });

    testWidgets('frozen timer: resume checks the time away and locks', (tester) async {
      await start(tester, 60);
      await send(tester, _leave);
      await wait(tester, const Duration(minutes: 10), frozen: true);
      expect(locks, 0);
      await send(tester, _comeBack);
      expect(locks, 1);
    });
  });

  group('picker (photo, scanner, folder)', () {
    testWidgets('Immediately: returning from the picker does not lock', (tester) async {
      await start(tester, 0);
      final picked = Completer<String>();
      final result = AppLifecycleManager.runWithPickerIgnore(() => picked.future);
      await send(tester, _leave);
      await wait(tester, const Duration(seconds: 40));
      picked.complete('photo');
      await tester.pump();
      await send(tester, _comeBack);
      expect(await result, 'photo');
      await wait(tester, const Duration(seconds: 5));
      expect(locks, 0);
    });

    testWidgets('Immediately: resumed a moment after the tail still does not lock', (tester) async {
      await start(tester, 0);
      final picked = Completer<void>();
      AppLifecycleManager.runWithPickerIgnore(() => picked.future);
      await send(tester, _leave);
      await wait(tester, const Duration(seconds: 20));
      picked.complete();
      await wait(tester, const Duration(milliseconds: 1500));
      expect(locks, 0);
      await send(tester, _comeBack);
      await wait(tester, const Duration(seconds: 5));
      expect(locks, 0);
    });

    testWidgets('30 s timeout: a 45 s scan does not lock', (tester) async {
      await start(tester, 30);
      final scanned = Completer<void>();
      AppLifecycleManager.runWithPickerIgnore(() => scanned.future);
      await send(tester, _leave);
      await wait(tester, const Duration(seconds: 45));
      scanned.complete();
      await tester.pump();
      await send(tester, _comeBack);
      await wait(tester, const Duration(seconds: 5));
      expect(locks, 0);
    });

    testWidgets('Home inside the picker: locks after the picker grace', (tester) async {
      await start(tester, 0);
      AppLifecycleManager.runWithPickerIgnore(() => Completer<void>().future);
      await send(tester, _leave);
      await wait(tester, AppLifecycleManager.pickerGrace - const Duration(seconds: 1));
      expect(locks, 0);
      await wait(tester, const Duration(seconds: 2));
      expect(locks, 1);
    });

    testWidgets('picker returned but the app stayed in the background: locks', (tester) async {
      await start(tester, 0);
      final picked = Completer<void>();
      AppLifecycleManager.runWithPickerIgnore(() => picked.future);
      await send(tester, _leave);
      await wait(tester, const Duration(seconds: 5));
      picked.complete();
      await wait(tester, AppLifecycleManager.pickerTail);
      expect(locks, 0);
      await wait(tester, AppLifecycleManager.pickerSettle + const Duration(milliseconds: 10));
      expect(locks, 1);
    });

    testWidgets('frozen during a picker that never returns: resume past the grace locks', (tester) async {
      await start(tester, 30);
      AppLifecycleManager.runWithPickerIgnore(() => Completer<void>().future);
      await send(tester, _leave);
      await wait(tester, const Duration(minutes: 30), frozen: true);
      await send(tester, _comeBack);
      expect(locks, 1);
    });

    testWidgets('biometric prompt (inactive only) never locks', (tester) async {
      await start(tester, 0);
      final done = Completer<bool>();
      AppLifecycleManager.runWithPickerIgnore(() => done.future);
      await send(tester, [AppLifecycleState.inactive]);
      await wait(tester, const Duration(seconds: 10));
      done.complete(true);
      await send(tester, [AppLifecycleState.resumed]);
      await wait(tester, const Duration(seconds: 5));
      expect(locks, 0);
    });
  });

  group('share sheet', () {
    testWidgets('Immediately: shared, target finished, came straight back: no lock', (tester) async {
      await start(tester, 0);
      final shared = Completer<void>();
      AppLifecycleManager.runWithShareSheet(() => shared.future);
      await send(tester, [AppLifecycleState.inactive]); // chooser
      await send(tester, [AppLifecycleState.hidden, AppLifecycleState.paused]); // target app
      await wait(tester, const Duration(seconds: 20));
      shared.complete();
      await tester.pump();
      await send(tester, _comeBack);
      await wait(tester, const Duration(seconds: 5));
      expect(locks, 0);
    });

    testWidgets('Immediately: shared and stayed in the other app: locks', (tester) async {
      await start(tester, 0);
      AppLifecycleManager.runWithShareSheet(() => Completer<void>().future);
      await send(tester, _leave);
      await wait(tester, AppLifecycleManager.shareGrace + const Duration(seconds: 1));
      expect(locks, 1);
      await send(tester, _comeBack);
      expect(locks, 1);
    });

    testWidgets('share returns at once and the user stays away: locks right after', (tester) async {
      await start(tester, 0);
      final shared = Completer<void>();
      AppLifecycleManager.runWithShareSheet(() => shared.future);
      await send(tester, _leave);
      shared.complete();
      await wait(tester, AppLifecycleManager.pickerTail);
      await wait(tester, AppLifecycleManager.pickerSettle + const Duration(milliseconds: 10));
      expect(locks, 1);
    });

    testWidgets('5 min timeout: the timeout, not the share grace, applies', (tester) async {
      await start(tester, 300);
      AppLifecycleManager.runWithShareSheet(() => Completer<void>().future);
      await send(tester, _leave);
      await wait(tester, const Duration(minutes: 4));
      expect(locks, 0);
      await wait(tester, const Duration(minutes: 1, seconds: 1));
      expect(locks, 1);
    });

    testWidgets('30 s timeout: away 40 s with the sheet returned at 10 s locks on resume', (tester) async {
      await start(tester, 30);
      final shared = Completer<void>();
      AppLifecycleManager.runWithShareSheet(() => shared.future);
      await send(tester, _leave);
      await wait(tester, const Duration(seconds: 10));
      shared.complete();
      await wait(tester, AppLifecycleManager.pickerTail);
      await wait(tester, const Duration(seconds: 30), frozen: true);
      await send(tester, _comeBack);
      expect(locks, 1);
    });
  });
}
