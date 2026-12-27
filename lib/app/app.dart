import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:narra/app/router.dart';
import 'package:narra/app/theme/app_theme.dart';
import 'package:narra/features/settings/domain/user_settings.dart';
import 'package:narra/features/settings/presentation/settings_controller.dart';

/// Root Material 3 widget for NARRA reacting dynamically to persisted user
/// theme preferences.
class NarraApp extends ConsumerWidget {
  const NarraApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final GoRouter router = ref.watch(appRouterProvider);
    final AsyncValue<UserSettings> settingsAsync = ref.watch(
      settingsControllerProvider,
    );
    final AppThemeMode appThemeMode =
        settingsAsync.valueOrNull?.appTheme ?? AppThemeMode.dark;

    return MaterialApp.router(
      title: 'NARRA',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: AppTheme.toMaterialThemeMode(appThemeMode),
      routerConfig: router,
    );
  }
}
