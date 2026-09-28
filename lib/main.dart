import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:dynamic_color/dynamic_color.dart';
import 'lifecycle/app_lifecycle_manager.dart';
import 'providers/vault_provider.dart';
import 'screens/vault_home_screen.dart';
import 'theme/app_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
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
    return DynamicColorBuilder(
      builder: (ColorScheme? lightDynamic, ColorScheme? darkDynamic) {
        return AppLifecycleManager(
          onAppBackgrounded: () {
            // Immediately lock vault & purge volatile keys on backgrounding (FR-2.3)
            ref.read(vaultProvider.notifier).lockVault();
          },
          child: MaterialApp(
            title: 'Vaulet',
            debugShowCheckedModeBanner: false,
            theme: AppTheme.lightTheme(lightDynamic),
            darkTheme: AppTheme.darkTheme(darkDynamic),
            themeMode: ThemeMode.system,
            home: const VaultHomeScreen(),
          ),
        );
      },
    );
  }
}
