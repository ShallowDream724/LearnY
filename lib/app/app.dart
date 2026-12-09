import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import '../core/design/theme.dart';
import '../core/design/app_font.dart';
import '../core/design/app_materials.dart';
import '../core/design/course_identity.dart';
import '../features/courses/providers/course_identity_provider.dart';
import '../core/providers/providers.dart';
import '../core/router/router.dart';
import 'app_orientation.dart';

class LearnYApp extends ConsumerStatefulWidget {
  const LearnYApp({super.key});

  @override
  ConsumerState<LearnYApp> createState() => _LearnYAppState();
}

class _LearnYAppState extends ConsumerState<LearnYApp>
    with WidgetsBindingObserver {
  late final GoRouter _router;
  bool _wasBackgrounded = false;

  @override
  void initState() {
    super.initState();
    AppFont.registerLicense();
    WidgetsBinding.instance.addObserver(this);
    ref.read(appForegroundOpenedAtProvider);
    ref.read(appSessionCoordinatorProvider);
    unawaited(ref.read(appUpdateInfoProvider.future));
    unawaited(AppOrientation.restoreDefault());
    _router = buildRouter(ref: ref);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _router.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    ref.read(appSessionCoordinatorProvider).handleLifecycleStateChanged(state);
    switch (state) {
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        _wasBackgrounded = true;
      case AppLifecycleState.resumed:
        if (_wasBackgrounded) {
          _wasBackgrounded = false;
          ref
              .read(appForegroundOpenedAtProvider.notifier)
              .state = DateTime.fromMillisecondsSinceEpoch(
            DateTime.now().millisecondsSinceEpoch,
          );
        }
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(themeModeProvider);
    final courseIdentities =
        ref.watch(courseIdentitiesProvider).unwrapPrevious().valueOrNull ??
        const <String, CourseIdentity>{};

    return MaterialApp.router(
      title: 'LearnY',
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: switch (themeMode) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      },
      routerConfig: _router,
      builder: (context, child) =>
          CourseIdentityScope(identities: courseIdentities, child: child!),
    );
  }
}
