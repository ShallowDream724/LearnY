import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learn_y/app/app.dart';
import 'package:learn_y/core/design/study_sliver_app_bar.dart';
import 'package:learn_y/core/design/typography.dart';
import 'package:learn_y/core/providers/connectivity_provider.dart';
import 'package:learn_y/core/providers/providers.dart';
import 'package:learn_y/core/router/router.dart';
import 'package:learn_y/demo/demo_environment.dart';
import 'package:learn_y/features/home/home_screen.dart';

void main() {
  for (final platform in [TargetPlatform.windows, TargetPlatform.android]) {
    testWidgets('four $platform headings retain their own typography', (
      tester,
    ) async {
      final demo = (await tester.runAsync(() => DemoEnvironment.create()))!;
      addTearDown(demo.dispose);
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = platform == TargetPlatform.windows
          ? const Size(1440, 960)
          : const Size(390, 844);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...demo.overrides,
            connectivityProvider.overrideWith((ref) => _Connected()),
            appSessionCoordinatorProvider.overrideWith(
              (ref) => AppSessionCoordinator(
                RiverpodAppSessionCoordinatorDelegate(ref),
                scheduleTask: (_, _) async {},
              ),
            ),
          ],
          child: const LearnYApp(),
        ),
      );
      Future<void> settle() async {
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 100));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
        }
        expect(tester.takeException(), isNull);
      }

      await settle();
      final router = GoRouter.of(tester.element(find.byType(HomeScreen)));
      for (final route in [
        Routes.home,
        Routes.assignments,
        Routes.courses,
        Routes.profile,
      ]) {
        router.go(route);
        await settle();
        final heading = find
            .descendant(
              of: find.byType(StudySliverAppBar),
              matching: find.byType(Text),
            )
            .first;
        final paragraph = tester.renderObject<RenderParagraph>(heading);
        final expected =
            platform == TargetPlatform.windows || route == Routes.profile
            ? AppTypography.headlineMedium
            : AppTypography.headlineSmall;
        expect(
          paragraph.text.style!.fontSize,
          expected.fontSize,
          reason: route,
        );
        expect(
          paragraph.text.style!.fontFamily,
          AppTypography.fontFamily,
          reason: route,
        );
        expect(paragraph.text.style!.height, expected.height, reason: route);
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      debugDefaultTargetPlatformOverride = null;
    });
  }
}

class _Connected extends StateNotifier<ConnectivityState>
    implements ConnectivityNotifier {
  _Connected() : super(const ConnectivityState(status: NetworkStatus.online));
}
