import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learn_y/core/design/homework_reminder_menu.dart';
import 'package:learn_y/core/design/study_menu_anchor.dart';
import 'package:learn_y/core/design/theme.dart';

void main() {
  testWidgets(
    'bottom-edge reminder opens above its trigger and returns the intended action',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 344);
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 1.8;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        MaterialApp(theme: AppTheme.dark, home: const Scaffold()),
      );
      final context = tester.element(find.byType(Scaffold));
      const anchor = Rect.fromLTWH(248, 300, 68, 40);
      final result = showHomeworkReminderMenu(
        context,
        title: '第七讲小组课后报告及随堂习题的实践与讨论',
        courseName: '微积分与线性代数',
        isNoSubmissionNeeded: false,
        anchor: anchor,
      );
      await tester.pumpAndSettle();
      final action = find.text('标记为无需提交');
      expect(tester.getBottomRight(action).dy, lessThan(anchor.top));
      expect(tester.getTopLeft(action).dx, greaterThan(0));
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(await result, HomeworkReminderMenuAction.markNoSubmissionNeeded);
    },
  );

  testWidgets(
    'outside dismissal differs from selecting a null filter and leaves the source intact',
    (tester) async {
      final choices = <int?>[];
      var builds = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              builds++;
              return Scaffold(
                body: StudyMenuButton<int?>(
                  tooltip: '范围',
                  items: const [
                    StudyMenuItem(value: null, label: '全部'),
                    StudyMenuItem(value: 1, label: '本周', checked: true),
                  ],
                  onSelected: choices.add,
                ),
              );
            },
          ),
        ),
      );
      final originalBuilds = builds;
      await tester.tap(find.byTooltip('范围'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(600, 400));
      await tester.pumpAndSettle();
      expect(choices, isEmpty);
      expect(find.text('全部'), findsNothing);
      await tester.tap(find.byTooltip('范围'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('全部'));
      await tester.pumpAndSettle();
      expect(choices, [null]);
      expect(builds, originalBuilds);
    },
  );

  testWidgets(
    'keyboard movement in a long menu skips disabled options and scrolls into view',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(350, 240);
      addTearDown(tester.view.reset);
      int? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StudyMenuButton<int>(
              tooltip: '分组',
              items: [
                for (var i = 0; i < 20; i++)
                  StudyMenuItem(
                    value: i,
                    label: '分组 $i',
                    checked: i == 16,
                    enabled: i != 17,
                  ),
              ],
              onSelected: (value) => selected = value,
            ),
          ),
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('分组 16').hitTestable(), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(find.text('分组 18').hitTestable(), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(selected, 18);
    },
  );
}
