import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:dynamic_color/dynamic_color.dart';
import 'lifecycle/app_lifecycle_manager.dart';
import 'link/link_overlay.dart';
import 'providers/vault_provider.dart';
import 'screens/backup_screen.dart';
import 'services/app_settings.dart';
import 'services/auto_backup.dart';
import 'services/error_log.dart';
import 'screens/vault_home_screen.dart';
import 'services/temp_files.dart';
import 'theme/app_theme.dart';
import 'theme/theme_controller.dart';
import 'widgets/app_snack.dart';

void main() {
  // Errors nothing else caught end up in the local error log (Settings ›
  // Error log), cleaned of anything that could be document text.
  runZonedGuarded<void>(() {
    WidgetsFlutterBinding.ensureInitialized();
    // Error messages can quote document text: keep them out of the system log
    // in builds that ship.
    if (kReleaseMode) debugPrint = (String? message, {int? wrapWidth}) {};
    ErrorLog.install();
    // Leftover decrypted copies from the last run.
    TempFiles.wipe();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    runApp(
      const ProviderScope(
        child: KeyVaultApp(),
      ),
    );
  }, (error, stack) {
    ErrorLog.record(error, stack, source: ErrorSource.zone);
    if (kDebugMode) debugPrint('Uncaught: $error\n$stack');
  });
}

/// For notices shown from outside any screen (automatic backups).
final GlobalKey<ScaffoldMessengerState> _messengerKey = GlobalKey<ScaffoldMessengerState>();
final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

class KeyVaultApp extends ConsumerWidget {
  const KeyVaultApp({super.key});

  /// Once per unlock, when the attachments are decrypted: run the automatic
  /// backup if it is due. Never blocks unlock; failures become a notice.
  static void _onVaultChanged(WidgetRef ref, VaultState? prev, VaultState next) {
    final ready = next.isAppUnlocked && next.attachmentsLoaded;
    final wasReady = prev != null && prev.isAppUnlocked && prev.attachmentsLoaded;
    if (!ready || wasReady) return;
    final container = ProviderScope.containerOf(ref.context, listen: false);
    Future<void>.delayed(const Duration(seconds: 3), () async {
      if (!container.read(vaultProvider).isAppUnlocked) return;
      final previousError = await AppSettings.getAutoBackupError();
      final result = await AutoBackup.runIfDue(
        notifier: container.read(vaultProvider.notifier),
        readState: () => container.read(vaultProvider),
      );
      final message = switch (result.status) {
        AutoBackupStatus.failed => result.message,
        // Not due this time, but the last attempt failed: say so again.
        AutoBackupStatus.skipped when result.message == 'Not due' => previousError?.$1,
        _ => null,
      };
      if (message == null || !container.read(vaultProvider).isAppUnlocked) return;
      final messenger = _messengerKey.currentState;
      if (messenger == null) return;
      showAppSnackOn(
        messenger,
        message,
        icon: Icons.cloud_off_rounded,
        duration: const Duration(seconds: 8),
        actionLabel: 'Settings',
        onAction: () => _navigatorKey.currentState?.push(
          MaterialPageRoute<void>(builder: (_) => const BackupScreen()),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeSettings = ref.watch(themeProvider);
    ref.listen<VaultState>(vaultProvider, (prev, next) => _onVaultChanged(ref, prev, next));
    return DynamicColorBuilder(
      builder: (ColorScheme? lightDynamic, ColorScheme? darkDynamic) {
        AppTheme.dynamicLight = lightDynamic;
        AppTheme.dynamicDark = darkDynamic;
        return AppLifecycleManager(
          onAppBackgrounded: () {
            // Immediately lock vault, clear decrypted entries & purge volatile keys
            ref.read(vaultProvider.notifier).lockVault();
          },
          child: MaterialApp(
            title: 'Vauleto',
            scaffoldMessengerKey: _messengerKey,
            navigatorKey: _navigatorKey,
            debugShowCheckedModeBanner: false,
            theme: AppTheme.build(AppTheme.scheme(themeSettings.themeId, Brightness.light, lightDynamic)),
            darkTheme: AppTheme.build(AppTheme.scheme(themeSettings.themeId, Brightness.dark, darkDynamic)),
            themeMode: themeSettings.mode,
            themeAnimationDuration: const Duration(milliseconds: 300),
            builder: (context, child) => LinkOverlay(navigatorKey: _navigatorKey, child: _SolidNavigationBar(child: child!)),
            home: const VaultHomeScreen(),
          ),
        );
      },
    );
  }
}

/// Keeps app content above the system navigation bar and paints the bar in
/// the app background colour, instead of drawing content underneath it.
class _SolidNavigationBar extends StatelessWidget {
  final Widget child;
  const _SolidNavigationBar({required this.child});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final mq = MediaQuery.of(context);
    final navBar = mq.viewPadding.bottom;
    final style = SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
      statusBarBrightness: dark ? Brightness.dark : Brightness.light,
      systemNavigationBarColor: theme.scaffoldBackgroundColor,
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarIconBrightness: dark ? Brightness.light : Brightness.dark,
      systemNavigationBarContrastEnforced: false,
    );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: style,
      child: ColoredBox(
        color: theme.scaffoldBackgroundColor,
        child: Padding(
          padding: EdgeInsets.only(bottom: navBar),
          child: MediaQuery(
            data: mq.copyWith(
              padding: mq.padding.copyWith(bottom: 0),
              viewPadding: mq.viewPadding.copyWith(bottom: 0),
              // The keyboard covers the bar too; only the part above it counts.
              viewInsets: mq.viewInsets.copyWith(bottom: math.max(0, mq.viewInsets.bottom - navBar)),
              systemGestureInsets: mq.systemGestureInsets,
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}
