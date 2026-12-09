import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learn_y/core/api/models.dart' as api;
import 'package:learn_y/core/database/database.dart';
import 'package:learn_y/core/design/theme.dart';
import 'package:learn_y/core/schedule/schedule_models.dart';
import 'package:learn_y/core/schedule/schedule_projection.dart';
import 'package:learn_y/core/semester/academic_calendar.dart';
import 'package:learn_y/core/semester/semester_repository.dart';
import 'package:learn_y/features/home/providers/home_schedule_provider.dart';
import 'package:learn_y/features/home/widgets/schedule_browser.dart';
import 'package:learn_y/features/home/widgets/schedule_dialog.dart';

const _term = AcademicTermDates(
  id: '2026-2027-1',
  start: '2026-09-14',
  end: '2027-01-17',
  examStart: '2027-01-04',
  examEnd: '2027-01-17',
);
final _today = DateTime(2026, 10, 8);

Future<void> _pump(
  WidgetTester tester, {
  required double width,
  double scale = 1,
  bool known = true,
  DateTime? initial,
  AcademicTermDates term = _term,
  List<api.CalendarEvent> calendarEvents = const [],
  Map<String, String>? courseIdsByName,
}) async {
  await tester.pumpWidget(const SizedBox());
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 900);
  var selected = initial ?? _today;
  HomeScheduleSnapshot snapshotFor(List<HomeScheduleDayOption> days) =>
      buildHomeScheduleSnapshotFromCalendarEvents(
        days: days,
        events: calendarEvents,
        courseIdsByName: courseIdsByName,
      );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        academicCalendarProvider.overrideWithValue(
          AcademicCalendar(supplement: known ? [term] : []),
        ),
        semesterCatalogProvider.overrideWith(
          (ref) => Stream.value(
            known
                ? [
                    Semester(
                      id: term.id,
                      startDate: term.start,
                      endDate: term.end,
                      startYear: 2026,
                      endYear: 2027,
                      type: 'fall',
                    ),
                  ]
                : [],
          ),
        ),
        homeScheduleTodayProvider.overrideWithValue(_today),
        scheduleWeekProvider.overrideWith(
          (ref, week) => Stream.value(
            ScheduleState(
              snapshot: snapshotFor(buildHomeScheduleDays(week)),
              hasCalendarData: true,
            ),
          ),
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.light.copyWith(
          platform: width < 600
              ? TargetPlatform.android
              : TargetPlatform.windows,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: StatefulBuilder(
                builder: (context, setState) {
                  final days = buildHomeScheduleDays(
                    scheduleWeekStart(selected),
                    today: _today,
                  );
                  return ScheduleBrowser(
                    days: days,
                    today: _today,
                    selectedDate: selected,
                    term: known ? term : null,
                    onDateSelected: (date) => setState(() => selected = date),
                    snapshot: snapshotFor(days),
                    onOpenCourse: (_) {},
                    onOpenWeek: () => showScheduleDialog(
                      context,
                      initialDate: selected,
                      onOpenCourse: (_) {},
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'day and week browsing display the viewed week and return to today',
    (tester) async {
      addTearDown(tester.view.reset);
      await _pump(tester, width: 1280);
      expect(find.text('第 4 周 · 周四 · 10/8'), findsOneWidget);
      for (var i = 0; i < 4; i++) {
        await tester.tap(find.byTooltip('后一天'));
        await tester.pumpAndSettle();
      }
      expect(find.text('第 5 周 · 周一 · 10/12'), findsOneWidget);
      await tester.tap(find.byTooltip('回到今天'));
      await tester.pumpAndSettle();
      expect(find.text('第 4 周 · 周四 · 10/8'), findsOneWidget);
      await tester.tap(find.byTooltip('查看整周课表'));
      await tester.pumpAndSettle();
      expect(find.text('第 4 周 · 2026年 10/5 - 10/11'), findsOneWidget);
      await tester.tap(find.byTooltip('下一周'));
      await tester.pumpAndSettle();
      expect(find.text('第 5 周 · 2026年 10/12 - 10/18'), findsOneWidget);
      await tester.tap(find.byTooltip('回到今天'));
      await tester.pumpAndSettle();
      expect(find.text('第 4 周 · 2026年 10/5 - 10/11'), findsOneWidget);
    },
  );
  testWidgets(
    'unknown dates show pending week and partial opening week shows one',
    (tester) async {
      addTearDown(tester.view.reset);
      await _pump(tester, width: 390, known: false);
      expect(find.text('周次待确认 · 周四 · 10/8'), findsOneWidget);
      await tester.tap(find.byTooltip('查看整周课表'));
      await tester.pumpAndSettle();
      expect(find.text('周次待确认 · 2026年 10/5 - 10/11'), findsOneWidget);
      const spring = AcademicTermDates(
        id: '2025-2026-2',
        start: '2026-02-25',
        end: '2026-06-28',
      );
      await _pump(
        tester,
        width: 390,
        initial: DateTime(2026, 2, 25),
        term: spring,
      );
      expect(find.text('第 1 周 · 周三 · 2/25'), findsOneWidget);
      await tester.tap(find.byTooltip('查看整周课表'));
      await tester.pumpAndSettle();
      expect(find.text('第 1 周 · 2026年 2/23 - 3/1'), findsOneWidget);
    },
  );
  testWidgets('week heading remains complete on small screens and large text', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    for (final width in [320.0, 390.0, 1440.0]) {
      for (final scale in [1.0, 2.0]) {
        await _pump(tester, width: width, scale: scale);
        expect(find.text('第 4 周 · 周四 · 10/8'), findsOneWidget);
        expect(tester.takeException(), isNull, reason: 'day $width/$scale');
        await tester.tap(find.byTooltip('查看整周课表'));
        await tester.pumpAndSettle();
        expect(find.text('第 4 周 · 2026年 10/5 - 10/11'), findsOneWidget);
        expect(tester.takeException(), isNull, reason: 'week $width/$scale');
        expect(find.byTooltip('下一周').hitTestable(), findsOneWidget);
      }
    }
  });

  testWidgets(
    'daily and weekly views identify the two exam weeks across years',
    (tester) async {
      addTearDown(tester.view.reset);
      await _pump(tester, width: 320, scale: 2, initial: DateTime(2027, 1, 4));
      expect(find.text('第 17 周 · 考试周 · 周一 · 2027/1/4'), findsOneWidget);
      expect(find.text('当天暂无教务安排'), findsOneWidget);
      await tester.tap(find.byTooltip('查看整周课表'));
      await tester.pumpAndSettle();
      expect(find.text('第 17 周 · 考试周 · 2027年 1/4 - 1/10'), findsOneWidget);
      await tester.tap(find.byTooltip('下一周'));
      await tester.pumpAndSettle();
      expect(find.text('第 18 周 · 考试周 · 2027年 1/11 - 1/17'), findsOneWidget);
      expect(find.text('本周暂无教务安排'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('future exams with full-width clocks render in timed order', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    await _pump(
      tester,
      width: 1280,
      initial: DateTime(2027, 1, 11),
      courseIdsByName: const {'高等数学': 'math'},
      calendarEvents: const [
        api.CalendarEvent(
          location: '考场 B',
          status: '考试',
          startTime: '11：15',
          endTime: '12：40',
          date: '20270111',
          courseName: '【考试】线性代数',
        ),
        api.CalendarEvent(
          location: '考场 A',
          status: '考试',
          startTime: '9：30',
          endTime: '11：00',
          date: '20270111',
          courseName: '高等数学',
        ),
      ],
    );
    final early = find.text('【考试】高等数学');
    final late = find.text('【考试】线性代数');
    expect(tester.getTopLeft(early).dx, lessThan(tester.getTopLeft(late).dx));
    await tester.tap(early);
    await tester.pumpAndSettle();
    expect(find.text('09:30-11:00\n考场 A'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, '进入课程'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '关闭'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('查看整周课表'));
    await tester.pumpAndSettle();
    final earlyBlock = find.descendant(
      of: find.byType(Dialog),
      matching: find.byTooltip('【考试】高等数学\n09:30-11:00\n考场 A'),
    );
    final lateBlock = find.descendant(
      of: find.byType(Dialog),
      matching: find.byTooltip('【考试】线性代数\n11:15-12:40\n考场 B'),
    );
    expect(
      tester.getTopLeft(earlyBlock).dy,
      lessThan(tester.getTopLeft(lateBlock).dy),
    );
    expect(find.textContaining('时间待定'), findsNothing);
    await tester.tap(earlyBlock);
    await tester.pumpAndSettle();
    expect(find.text('09:30-11:00\n考场 A'), findsOneWidget);
  });
}
