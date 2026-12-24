import 'dart:async';

import 'package:flutter/material.dart';
import '../security/crypto_service.dart';
import '../services/temp_files.dart';
import '../services/app_settings.dart';

class AppLifecycleManager extends StatefulWidget {
  final Widget child;
  final VoidCallback onAppBackgrounded;

  /// Nested-safe counter so overlapping pickers/biometric prompts don't unlock the lock skip window.
  static int _pickerIgnoreDepth = 0;

  static bool get isSystemPickerActive => _pickerIgnoreDepth > 0;

  /// Helper to safely execute a system picker/intent block without triggering background lock
  static Future<T> runWithPickerIgnore<T>(Future<T> Function() block) async {
    _pickerIgnoreDepth++;
    try {
      return await block();
    } finally {
      Future.delayed(const Duration(milliseconds: 1200), () {
        if (_pickerIgnoreDepth > 0) {
          _pickerIgnoreDepth--;
        }
      });
    }
  }

  const AppLifecycleManager({
    super.key,
    required this.child,
    required this.onAppBackgrounded,
  });

  @override
  State<AppLifecycleManager> createState() => _AppLifecycleManagerState();
}

class _AppLifecycleManagerState extends State<AppLifecycleManager> with WidgetsBindingObserver {
  Timer? _lockTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    _lockTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _cancelPendingLock() {
    _lockTimer?.cancel();
    _lockTimer = null;
  }

  Future<void> _scheduleLock() async {
    _cancelPendingLock();
    final seconds = await AppSettings.getLockTimeoutSeconds();
    if (!mounted) return;

    void doLock() {
      CryptoService.wipeInMemoryKey();
      widget.onAppBackgrounded();
      TempFiles.wipe(olderThan: const Duration(minutes: 5));
    }

    if (seconds <= 0) {
      doLock();
      return;
    }

    _lockTimer = Timer(Duration(seconds: seconds), doLock);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (AppLifecycleManager.isSystemPickerActive) {
      return;
    }

    if (state == AppLifecycleState.resumed) {
      _cancelPendingLock();
      return;
    }

    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      _scheduleLock();
    }
  }

  @override
  Widget build(BuildContext context) {
    return widget.child;
  }
}
