import 'package:flutter/material.dart';
import '../security/crypto_service.dart';

class AppLifecycleManager extends StatefulWidget {
  final Widget child;
  final VoidCallback onAppBackgrounded;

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
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.inactive) {
      // Clear in-memory decryption secrets & reset reveal lock state immediately (FR-2.3)
      CryptoService.wipeInMemoryKey();
      widget.onAppBackgrounded();
    }
  }

  @override
  Widget build(BuildContext context) {
    return widget.child;
  }
}
