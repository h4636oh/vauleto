import 'package:flutter/material.dart';
import '../security/crypto_service.dart';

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
      // Delay decrement so Flutter lifecycle can settle after the picker closes.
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
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (AppLifecycleManager.isSystemPickerActive) {
      return;
    }

    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      CryptoService.wipeInMemoryKey();
      widget.onAppBackgrounded();
    }
  }

  @override
  Widget build(BuildContext context) {
    return widget.child;
  }
}
