import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:dynamic_color/dynamic_color.dart';
import 'lifecycle/app_lifecycle_manager.dart';
import 'providers/vault_provider.dart';
import 'screens/vault_home_screen.dart';
import 'services/temp_files.dart';
import 'theme/app_theme.dart';
import 'theme/theme_controller.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Error messages can quote document text: keep them out of the system log
  // in builds that ship.
  if (kReleaseMode) debugPrint = (String? message, {int? wrapWidth}) {};
  // Leftover decrypted copies from the last run.
  TempFiles.wipe();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  runApp(
    const ProviderScope(
      child: KeyVaultApp(),
    ),
  );
}

class KeyVaultApp extends ConsumerWidget {
  const KeyVaultApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeSettings = ref.watch(themeProvider);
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
            debugShowCheckedModeBanner: false,
            theme: AppTheme.build(AppTheme.scheme(themeSettings.themeId, Brightness.light, lightDynamic)),
            darkTheme: AppTheme.build(AppTheme.scheme(themeSettings.themeId, Brightness.dark, darkDynamic)),
            themeMode: themeSettings.mode,
            themeAnimationDuration: const Duration(milliseconds: 300),
            builder: (context, child) => _SolidNavigationBar(child: child!),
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
