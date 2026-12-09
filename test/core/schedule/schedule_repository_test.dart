import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learn_y/core/api/enums.dart';
import 'package:learn_y/core/api/learning_read_api.dart';
import 'package:learn_y/core/api/models.dart' as api;
import 'package:learn_y/core/api/registrar_calendar_api.dart';
import 'package:learn_y/core/api/utils.dart' show jsonpExtractorName;
import 'package:learn_y/core/database/app_state_keys.dart';
import 'package:learn_y/core/database/database.dart';
import 'package:learn_y/core/schedule/schedule_cache_codec.dart';
import 'package:learn_y/core/schedule/schedule_models.dart';
import 'package:learn_y/core/schedule/schedule_projection.dart';
import 'package:learn_y/core/schedule/schedule_repository.dart';
import 'package:learn_y/core/sync/sync_operation.dart';

import '../../support/academic_calendar_fixture.dart';

void main() {
  const semester = ScheduleRepository.calendarCacheScope;
  final days = buildHomeScheduleDays(DateTime(2026, 9, 7));

  test(
    'local recurrence uses maintained teaching bounds instead of Learn metadata',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await _saveAutumnTerm(db);
      await db.upsertCourse(
        CoursesCompanion.insert(
          id: 'autumn-course',
          name: 'Autumn course',
          chineseName: 'Autumn course',
          courseType: 'student',
          semesterId: '2026-2027-1',
          timeAndLocationJson: Value(jsonEncode(['星期一第1节(全周)，六教101'])),
        ),
      );
      final repository = ScheduleRepository(
        database: db,
        apiClient: CalendarFake(),
        academicCalendar: await loadUndergraduateAcademicCalendarFixture(),
      );
      addTearDown(repository.dispose);
      final beforeTeachingTerm = await repository
          .watch(
            days: buildHomeScheduleDays(DateTime(2026, 9, 7)),
            fetchRemote: false,
            operation: SyncOperation(),
          )
          .first;
      expect(
        beforeTeachingTerm.snapshot.itemsByDateKey.values.expand(
          (items) => items,
        ),
        isEmpty,
      );
      final firstTeachingWeek = await repository
          .watch(
            days: buildHomeScheduleDays(DateTime(2026, 9, 14)),
            fetchRemote: false,
            operation: SyncOperation(),
          )
          .first;
      expect(
        firstTeachingWeek.snapshot.itemsByDateKey.values
            .expand((items) => items)
            .single
            .courseId,
        'autumn-course',
      );
    },
  );

  test('campus authorization failure survives retry backoff', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final client = CalendarFake()
      ..error = const RegistrarException(RegistrarFailure.campusAccess);
    final repository = ScheduleRepository(database: db, apiClient: client);
    await repository
        .watch(days: days, fetchRemote: true, operation: SyncOperation())
        .take(3)
        .toList();
    final state = await repository
        .watch(days: days, fetchRemote: true, operation: SyncOperation())
        .first;
    expect(state.failure, ScheduleFailure.campusAccess);
    expect(state.isRefreshing, isFalse);
    expect(client.calls, hasLength(1));
  });

  test(
    'exam dates only project meetings explicitly scheduled for those weeks',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await _saveAutumnTerm(db);
      await db.upsertCourse(
        CoursesCompanion.insert(
          id: 'exam-weeks-routine',
          name: 'Course',
          chineseName: '课程',
          courseType: 'student',
          semesterId: '2026-2027-1',
          timeAndLocationJson: Value(
            jsonEncode([
              '星期一第1节，未指定周次',
              '星期一第2节(全周)，全周',
              'Section 3 of Mon (Week odd), Odd',
              '第17周星期一第4节，明确安排',
              '第16-18周(双周)星期一第5节，明确双周',
            ]),
          ),
        ),
      );
      final repository = ScheduleRepository(
        database: db,
        apiClient: CalendarFake(),
        academicCalendar: await loadUndergraduateAcademicCalendarFixture(),
      );
      addTearDown(repository.dispose);

      for (final (date, expected) in [
        (DateTime(2026, 12, 28), ['未指定周次', '全周', '明确双周']),
        (DateTime(2027, 1, 4), ['明确安排']),
        (DateTime(2027, 1, 11), ['明确双周']),
      ]) {
        final days = buildHomeScheduleDays(date);
        final state = await repository
            .watch(days: days, fetchRemote: false, operation: SyncOperation())
            .first;
        expect(
          state.snapshot.itemsFor(days.first).map((item) => item.location),
          expected,
        );
      }
    },
  );

  test(
    'newly published exam events replace earlier empty exam-week caches',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await _saveAutumnTerm(db);
      await _saveRoutineCourse(db);
      var now = DateTime(2027, 1, 4, 8);
      await _markCourseCatalogFresh(db, now);
      final client = CalendarFake();
      final repository = ScheduleRepository(
        database: db,
        apiClient: client,
        academicCalendar: await loadUndergraduateAcademicCalendarFixture(),
        now: () => now,
      );
      addTearDown(repository.dispose);
      final week17 = buildHomeScheduleDays(DateTime(2027, 1, 4));
      final week18 = buildHomeScheduleDays(DateTime(2027, 1, 11));
      Future<ScheduleState> readWeek(
        List<HomeScheduleDayOption> days, {
        required bool fetchRemote,
        int states = 1,
      }) async {
        final values = await repository
            .watch(
              days: days,
              fetchRemote: fetchRemote,
              operation: SyncOperation(),
            )
            .take(states)
            .toList();
        return values.last;
      }

      final empty = await readWeek(week17, fetchRemote: true, states: 3);
      expect(empty.hasCalendarData, isTrue);
      expect(empty.snapshot.hasRoutineData, isFalse);
      expect(empty.snapshot.itemsFor(week17.first), isEmpty);
      expect(empty.snapshot.authoritativeDateKeys, contains('2027-01-04'));

      now = now.add(const Duration(hours: 12));
      await _markCourseCatalogFresh(db, now);
      client.events = parseRegistrarCalendar(
        '$jsonpExtractorName(${jsonEncode([
          {'nq': '20270104', 'nr': '课程甲期末考试', 'fl': 'fixture-unknown', 'kssj': '8：45', 'jssj': '10：15', 'dd': '考场 1'},
          {'nq': '20270117', 'nr': '课程乙期末考试', 'fl': 'fixture-unknown', 'kssj': '15：45', 'jssj': '17：15', 'dd': '考场 2'},
        ])})',
      );
      final refreshed = await readWeek(week17, fetchRemote: true, states: 3);
      final exam = refreshed.snapshot.itemsFor(week17.first).single;
      expect(exam.courseName, '课程甲期末考试');
      expect(exam.source, ScheduleItemSource.registrar);
      expect(exam.timeLabel, '08:45-10:15');
      expect(exam.location, '考场 1');

      final cached = await readWeek(week18, fetchRemote: false);
      final lastExam = cached.snapshot.itemsFor(week18.last).single;
      expect(lastExam.courseName, '课程乙期末考试');
      expect(lastExam.timeLabel, '15:45-17:15');
      expect(lastExam.location, '考场 2');
      expect(client.calls, List.filled(2, '2026-12-28/2027-01-17'));
    },
  );

  test(
    'old cached exam times display in chronological order offline',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await _saveAutumnTerm(db);
      final examWeek = buildHomeScheduleDays(DateTime(2027, 1, 11));
      await db.setState(
        AppStateKeys.scheduleWeekSnapshot(semester, examWeek.first.dateKey),
        encodeHomeScheduleSnapshotCachePayload(
          semesterId: semester,
          snapshot: HomeScheduleSnapshot(
            days: examWeek,
            authoritativeDateKeys: {examWeek.first.dateKey},
            itemsByDateKey: {
              examWeek.first.dateKey: const [
                TodayScheduleItem(
                  courseName: '后场考试',
                  startTime: '11:15',
                  endTime: '12:40',
                  location: '考场 B',
                ),
                TodayScheduleItem(
                  courseName: '早场考试',
                  startTime: '9：30',
                  endTime: '11：00',
                  location: '考场 A',
                ),
              ],
            },
          ),
        ),
      );
      final client = CalendarFake();
      final repository = ScheduleRepository(
        database: db,
        apiClient: client,
        academicCalendar: await loadUndergraduateAcademicCalendarFixture(),
        now: () => DateTime(2026, 12, 9),
      );
      addTearDown(repository.dispose);
      final state = await repository
          .watch(days: examWeek, fetchRemote: false, operation: SyncOperation())
          .first;
      expect(
        state.snapshot.itemsFor(examWeek.first).map((item) => item.timeLabel),
        ['09:30-11:00', '11:15-12:40'],
      );
      expect(state.snapshot.authoritativeDateKeys, {examWeek.first.dateKey});
      expect(client.calls, isEmpty);
    },
  );

  test(
    'an unknown range keeps independent weekly fetches and empty-week caches',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final client = CalendarFake();
      final repository = ScheduleRepository(database: db, apiClient: client);
      for (final start in [DateTime(2026, 9, 7), DateTime(2026, 9, 14)]) {
        final result = await repository
            .watch(
              days: buildHomeScheduleDays(start),
              fetchRemote: true,
              operation: SyncOperation(),
            )
            .take(3)
            .toList();
        expect(result.last.hasCalendarData, isTrue);
      }
      expect(client.calls, ['2026-09-07/2026-09-13', '2026-09-14/2026-09-20']);
      final cached = await repository
          .watch(days: days, fetchRemote: true, operation: SyncOperation())
          .first;
      expect(cached.hasCalendarData, isTrue);
      expect(cached.isRefreshing, isFalse);
      expect(client.calls, hasLength(2));
      await db.clearUserScopedData();
      for (final first in ['2026-09-07', '2026-09-14']) {
        expect(
          await db.getState(AppStateKeys.scheduleWeekSnapshot(semester, first)),
          isNull,
        );
        expect(
          await db.getState(AppStateKeys.scheduleWeekRefresh(semester, first)),
          isNull,
        );
      }
    },
  );

  test(
    'nearby weeks share a bounded request and are available offline',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await _saveAutumnTerm(db);
      final client = CalendarFake()
        ..pending = Completer<List<api.CalendarEvent>>();
      final repository = ScheduleRepository(
        database: db,
        apiClient: client,
        academicCalendar: await loadUndergraduateAcademicCalendarFixture(),
        now: () => DateTime(2026, 9, 14),
      );
      addTearDown(repository.dispose);
      final firstOperation = SyncOperation();
      final firstTask = repository
          .watch(
            days: buildHomeScheduleDays(DateTime(2026, 9, 14)),
            fetchRemote: true,
            operation: firstOperation,
          )
          .toList();
      await client.started.future;
      expect(client.calls, ['2026-09-14/2026-10-04']);

      final secondDays = buildHomeScheduleDays(DateTime(2026, 9, 21));
      final secondRefreshing = Completer<void>();
      final secondTask = repository
          .watch(
            days: secondDays,
            fetchRemote: true,
            operation: SyncOperation(),
          )
          .firstWhere((state) {
            if (state.isRefreshing && !secondRefreshing.isCompleted) {
              secondRefreshing.complete();
            }
            return !state.isRefreshing &&
                state.snapshot.itemsFor(secondDays.first).isNotEmpty;
          });
      await secondRefreshing.future;
      firstOperation.cancel();
      client.pending!.complete([_eventOn('2026-09-21')]);
      await firstTask;
      final second = await secondTask;
      expect(
        second.snapshot.itemsFor(secondDays.first).single.courseName,
        'Remote course',
      );
      expect(client.calls, hasLength(1));

      for (
        var week = DateTime(2026, 9, 14);
        !week.isAfter(DateTime(2026, 9, 28));
        week = week.add(const Duration(days: 7))
      ) {
        final key = AppStateKeys.scheduleWeekSnapshot(
          semester,
          buildHomeScheduleDays(week).first.dateKey,
        );
        expect(await db.getState(key), isNotNull, reason: key);
      }
      expect(
        await db.getState(
          AppStateKeys.scheduleWeekSnapshot(semester, '2026-10-05'),
        ),
        isNull,
      );

      client.fail = true;
      final offlineRepository = ScheduleRepository(
        database: db,
        apiClient: client,
        academicCalendar: await loadUndergraduateAcademicCalendarFixture(),
        now: () => DateTime(2026, 9, 14),
      );
      addTearDown(offlineRepository.dispose);
      final offline = await offlineRepository
          .watch(
            days: secondDays,
            fetchRemote: true,
            operation: SyncOperation(),
          )
          .first;
      expect(offline.snapshot.itemsFor(secondDays.first), hasLength(1));
      expect(offline.isRefreshing, isFalse);
      expect(client.calls, hasLength(1));
    },
  );

  test(
    'successful term coverage keeps a registrar-empty holiday week empty',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await _saveAutumnTerm(db);
      await _saveRoutineCourse(db);
      await _markCourseCatalogFresh(db, DateTime(2026, 10, 5));
      final holidayDays = buildHomeScheduleDays(DateTime(2026, 10, 5));
      final client = CalendarFake()..events = [_eventOn('2026-09-14')];
      final repository = ScheduleRepository(
        database: db,
        apiClient: client,
        academicCalendar: await loadUndergraduateAcademicCalendarFixture(),
        now: () => DateTime(2026, 10, 5),
      );
      addTearDown(repository.dispose);

      final states = await repository
          .watch(
            days: holidayDays,
            fetchRemote: true,
            operation: SyncOperation(),
          )
          .take(3)
          .toList();

      expect(states.first.snapshot.itemsFor(holidayDays.first), hasLength(1));
      expect(states.last.snapshot.itemsFor(holidayDays.first), isEmpty);
      expect(
        states.last.snapshot.authoritativeDateKeys,
        containsAll(holidayDays.map((day) => day.dateKey)),
      );
    },
  );

  test('failed refresh preserves previously confirmed empty dates', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await _saveAutumnTerm(db);
    await _saveRoutineCourse(db);
    await _markCourseCatalogFresh(db, DateTime(2026, 10, 5));
    final holidayDays = buildHomeScheduleDays(DateTime(2026, 10, 5));
    await db.setState(
      AppStateKeys.scheduleWeekSnapshot(semester, holidayDays.first.dateKey),
      encodeHomeScheduleSnapshotCachePayload(
        semesterId: semester,
        snapshot: HomeScheduleSnapshot(
          days: holidayDays,
          itemsByDateKey: {
            for (final day in holidayDays)
              day.dateKey: const <TodayScheduleItem>[],
          },
          authoritativeDateKeys: holidayDays.map((day) => day.dateKey).toSet(),
        ),
      ),
    );
    final repository = ScheduleRepository(
      database: db,
      apiClient: CalendarFake()..fail = true,
      academicCalendar: await loadUndergraduateAcademicCalendarFixture(),
      now: () => DateTime(2026, 10, 5),
    );
    addTearDown(repository.dispose);

    final states = await repository
        .watch(days: holidayDays, fetchRemote: true, operation: SyncOperation())
        .take(3)
        .toList();

    expect(states.last.failure, ScheduleFailure.network);
    expect(states.last.snapshot.itemsFor(holidayDays.first), isEmpty);
    expect(
      states.last.snapshot.authoritativeDateKeys,
      contains(holidayDays.first.dateKey),
    );
  });

  test(
    'legacy successful term cache is upgraded to authoritative coverage',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await _saveAutumnTerm(db);
      await _saveRoutineCourse(db);
      await _markCourseCatalogFresh(db, DateTime(2026, 10, 5));
      final holidayDays = buildHomeScheduleDays(DateTime(2026, 10, 5));
      await db.setState(
        AppStateKeys.scheduleWeekSnapshot(semester, holidayDays.first.dateKey),
        jsonEncode({
          'version': 2,
          'semesterId': semester,
          'days': holidayDays.map((day) => day.dateKey).toList(),
          'itemsByDateKey': <String, Object?>{},
        }),
      );
      final repository = ScheduleRepository(
        database: db,
        apiClient: CalendarFake()..fail = true,
        academicCalendar: await loadUndergraduateAcademicCalendarFixture(),
        now: () => DateTime(2026, 10, 5),
      );
      addTearDown(repository.dispose);

      final state = await repository
          .watch(
            days: holidayDays,
            fetchRemote: false,
            operation: SyncOperation(),
          )
          .first;

      expect(state.snapshot.itemsFor(holidayDays.first), isEmpty);
      expect(
        state.snapshot.authoritativeDateKeys,
        containsAll(holidayDays.map((day) => day.dateKey)),
      );
      expect(
        jsonDecode(
          (await db.getState(
            AppStateKeys.scheduleWeekSnapshot(
              semester,
              holidayDays.first.dateKey,
            ),
          ))!,
        )['version'],
        3,
      );
    },
  );

  test('cached classes remain available when remote refresh fails', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final cached = HomeScheduleSnapshot(
      days: days,
      itemsByDateKey: {
        days.first.dateKey: const [
          TodayScheduleItem(
            courseName: 'Cached course',
            startTime: '08:00',
            endTime: '09:35',
            location: 'Room 101',
          ),
        ],
      },
    );
    await db.setState(
      AppStateKeys.homeScheduleSnapshot,
      encodeHomeScheduleSnapshotCachePayload(
        semesterId: semester,
        snapshot: cached,
      ),
    );
    final client = CalendarFake()..fail = true;
    final repository = ScheduleRepository(database: db, apiClient: client);
    final states = await repository
        .watch(days: days, fetchRemote: true, operation: SyncOperation())
        .take(3)
        .toList();
    expect(
      states.first.snapshot.itemsFor(days.first).single.courseName,
      'Cached course',
    );
    expect(states[1].isRefreshing, isTrue);
    expect(states.last.failure, ScheduleFailure.network);
    expect(
      states.last.snapshot.itemsFor(days.first).single.courseName,
      'Cached course',
    );
  });

  test('confirmed empty calendar ends refreshing without an error', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final repository = ScheduleRepository(
      database: db,
      apiClient: CalendarFake(),
    );
    final states = await repository
        .watch(days: days, fetchRemote: true, operation: SyncOperation())
        .take(3)
        .toList();
    expect(states.last.isRefreshing, isFalse);
    expect(states.last.failure, isNull);
    expect(states.last.snapshot.itemsFor(days.first), isEmpty);
    expect(
      await db.getState(
        AppStateKeys.scheduleWeekSnapshot(semester, days.first.dateKey),
      ),
      isNotNull,
    );
  });

  test(
    'reopening an empty failed schedule preserves its failure during backoff',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final repository = ScheduleRepository(
        database: db,
        apiClient: CalendarFake()..fail = true,
      );
      await repository
          .watch(days: days, fetchRemote: true, operation: SyncOperation())
          .take(3)
          .toList();
      final state = await repository
          .watch(days: days, fetchRemote: true, operation: SyncOperation())
          .first;
      expect(state.failure, ScheduleFailure.network);
      expect(state.isRefreshing, isFalse);
    },
  );

  test(
    'disposing the account repository prevents a late term result from refilling cleared data',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await _saveAutumnTerm(db);
      final client = CalendarFake()
        ..pending = Completer<List<api.CalendarEvent>>();
      final repository = ScheduleRepository(
        database: db,
        apiClient: client,
        academicCalendar: await loadUndergraduateAcademicCalendarFixture(),
        now: () => DateTime(2026, 9, 14),
      );
      final task = repository
          .watch(
            days: buildHomeScheduleDays(DateTime(2026, 9, 14)),
            fetchRemote: true,
            operation: SyncOperation(),
          )
          .toList();
      await client.started.future;
      expect(client.calls, ['2026-09-14/2026-10-04']);
      repository.dispose();
      await db.clearUserScopedData();
      client.pending!.complete([_eventOn('2026-09-14')]);
      await task;
      for (final firstDay in ['2026-09-14', '2027-01-11']) {
        expect(
          await db.getState(
            AppStateKeys.scheduleWeekSnapshot(semester, firstDay),
          ),
          isNull,
        );
      }
      expect(
        await db.getState(
          AppStateKeys.scheduleWeekRefresh(
            'calendar-range-v1',
            '2026-2027-1:2026-09-14:2026-10-04',
          ),
        ),
        isNull,
      );
    },
  );

  test(
    'a transport timeout stops refreshing without replacing the cache',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final client = CalendarFake()
        ..error = TimeoutException('transport timed out');
      final repository = ScheduleRepository(database: db, apiClient: client);
      final states = await repository
          .watch(days: days, fetchRemote: true, operation: SyncOperation())
          .take(3)
          .toList();
      expect(states.last.failure, ScheduleFailure.timeout);
      expect(states.last.isRefreshing, isFalse);
      expect(
        await db.getState(
          AppStateKeys.scheduleWeekSnapshot(semester, days.first.dateKey),
        ),
        isNull,
      );
    },
  );

  test(
    'a slow course catalog does not delay the visible registrar week',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await _saveAutumnTerm(db);
      await db.deleteState(AppStateKeys.courseCatalogUpdatedAt('2026-2027-1'));
      final days = buildHomeScheduleDays(DateTime(2026, 10, 19));
      final client = CalendarFake()
        ..events = [_eventOn(days.first.dateKey)]
        ..pendingCatalog = Completer<List<api.CourseInfo>>();
      final repository = ScheduleRepository(
        database: db,
        apiClient: client,
        academicCalendar: await loadUndergraduateAcademicCalendarFixture(),
        now: () => DateTime(2026, 10, 19),
      );
      addTearDown(repository.dispose);

      final operation = SyncOperation();
      final visible = Completer<ScheduleState>();
      final done = repository
          .watch(days: days, fetchRemote: true, operation: operation)
          .firstWhere((state) {
            if (!visible.isCompleted &&
                state.snapshot.itemsFor(days.first).isNotEmpty) {
              visible.complete(state);
            }
            return visible.isCompleted && !state.isRefreshing;
          });
      final available = await visible.future;
      expect(
        available.snapshot.itemsFor(days.first).single.source,
        ScheduleItemSource.registrar,
      );
      expect(client.calls, ['2026-10-05/2026-10-25']);
      expect(client.pendingCatalog!.isCompleted, isFalse);
      client.pendingCatalog!.complete([]);
      expect((await done).failure, isNull);
    },
  );

  test(
    'a timed out range preserves old term coverage and retries only that range',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await _saveAutumnTerm(db);
      var now = DateTime(2026, 10, 19, 10);
      await _markCourseCatalogFresh(db, now);
      final historical = buildHomeScheduleDays(DateTime(2026, 9, 21));
      final current = buildHomeScheduleDays(now);
      final oldSnapshot = jsonEncode({
        'version': 2,
        'semesterId': semester,
        'days': historical.map((day) => day.dateKey).toList(),
        'itemsByDateKey': {
          historical.first.dateKey: [
            {'courseName': '历史教务记录', 'startTime': '08:00', 'endTime': '09:35'},
          ],
        },
      });
      final oldKey = AppStateKeys.scheduleWeekSnapshot(
        semester,
        historical.first.dateKey,
      );
      await db.setState(oldKey, oldSnapshot);
      final client = CalendarFake()
        ..error = DioException(
          requestOptions: RequestOptions(),
          type: DioExceptionType.receiveTimeout,
        );
      final repository = ScheduleRepository(
        database: db,
        apiClient: client,
        academicCalendar: await loadUndergraduateAcademicCalendarFixture(),
        now: () => now,
      );
      addTearDown(repository.dispose);
      Stream<ScheduleState> watch(List<HomeScheduleDayOption> days) =>
          repository.watch(
            days: days,
            fetchRemote: true,
            operation: SyncOperation(),
          );

      expect(
        (await watch(current).take(3).last).failure,
        ScheduleFailure.timeout,
      );
      expect((await watch(current).first).failure, ScheduleFailure.timeout);
      expect(await db.getState(oldKey), oldSnapshot);
      expect(
        await db.getState(
          AppStateKeys.scheduleWeekSnapshot(semester, current.first.dateKey),
        ),
        isNull,
      );

      now = now.add(const Duration(minutes: 2));
      client
        ..error = null
        ..events = [_eventOn(current.first.dateKey)];
      final recovered = await watch(current).take(3).last;
      expect(
        recovered.snapshot.itemsFor(current.first).single.courseName,
        'Remote course',
      );
      expect(recovered.failure, isNull);
      expect(client.calls, List.filled(2, '2026-10-05/2026-10-25'));
      final previous = await watch(historical).first;
      expect(
        previous.snapshot.itemsFor(historical.first).single.courseName,
        '历史教务记录',
      );
      expect(previous.snapshot.authoritativeDateKeys, hasLength(7));
    },
  );

  test('failed requests back off even when there is no cached schedule', () {
    final now = DateTime(2026, 9, 7, 12);
    expect(
      shouldFetchHomeScheduleRemoteSnapshot(
        semesterId: semester,
        cachedSnapshot: null,
        localSnapshot: emptyScheduleSnapshot(days),
        refreshState: HomeScheduleRemoteRefreshState(
          semesterId: semester,
          lastAttemptAt: now,
          hasSuccessfulRefresh: false,
        ),
        now: now.add(const Duration(seconds: 1)),
      ),
      isFalse,
    );
  });

  test(
    'opening the app fills uncached weeks after the visible group',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'learny-schedule-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final databaseFile = File('${directory.path}/schedule.sqlite');
      final db = AppDatabase(NativeDatabase(databaseFile));
      var firstDatabaseClosed = false;
      addTearDown(() async {
        if (!firstDatabaseClosed) await db.close();
      });
      await _saveAutumnTerm(db);
      var now = DateTime(2026, 12, 9, 9);
      await _markCourseCatalogFresh(db, now);
      final calendar = await loadUndergraduateAcademicCalendarFixture();
      final current = buildHomeScheduleDays(scheduleWeekStart(now));
      final farWeek = buildHomeScheduleDays(DateTime(2027, 1, 4));
      final laterExamWeek = buildHomeScheduleDays(DateTime(2027, 1, 11));
      final client = CalendarFake()
        ..events = [
          _eventOn(current.first.dateKey),
          _eventOn(farWeek.first.dateKey),
        ];
      final repository = ScheduleRepository(
        database: db,
        apiClient: client,
        now: () => now,
        academicCalendar: calendar,
      );
      addTearDown(repository.dispose);
      final farWeekSaved = db
          .watchState(
            AppStateKeys.scheduleWeekSnapshot(semester, farWeek.first.dateKey),
          )
          .firstWhere((value) => value != null);

      final currentState = await repository
          .watch(
            days: current,
            fetchRemote: true,
            operation: SyncOperation(),
            refreshRequestedAt: now,
            fillMissingCurrentTerm: true,
          )
          .take(3)
          .last;
      expect(currentState.snapshot.itemsFor(current.first), hasLength(1));
      expect(client.calls.first, '2026-12-07/2026-12-27');
      await farWeekSaved;
      expect(client.calls, hasLength(6));
      repository.dispose();
      await db.close();
      firstDatabaseClosed = true;

      now = now.add(const Duration(minutes: 1));
      final reopenedDb = AppDatabase(NativeDatabase(databaseFile));
      addTearDown(reopenedDb.close);
      final offlineClient = CalendarFake()..fail = true;
      final offlineRepository = ScheduleRepository(
        database: reopenedDb,
        apiClient: offlineClient,
        now: () => now,
        academicCalendar: calendar,
      );
      addTearDown(offlineRepository.dispose);
      final offline = await offlineRepository
          .watch(
            days: farWeek,
            fetchRemote: true,
            operation: SyncOperation(),
            refreshRequestedAt: now,
          )
          .take(3)
          .toList();
      for (final state in offline) {
        expect(state.snapshot.itemsFor(farWeek.first), hasLength(1));
      }
      expect(offline.last.failure, ScheduleFailure.network);
      expect(offlineClient.calls, ['2026-12-28/2027-01-17']);

      final restarted = ScheduleRepository(
        database: reopenedDb,
        apiClient: client,
        now: () => now,
        academicCalendar: calendar,
      );
      addTearDown(restarted.dispose);
      expect(client.calls, hasLength(6));

      final refreshed = await restarted
          .watch(
            days: current,
            fetchRemote: true,
            operation: SyncOperation(),
            refreshRequestedAt: now,
            fillMissingCurrentTerm: true,
          )
          .take(3)
          .last;
      expect(refreshed.failure, isNull);
      expect(client.calls, hasLength(7));
      expect(client.calls.last, client.calls.first);

      now = now.add(const Duration(hours: 12));
      await _markCourseCatalogFresh(reopenedDb, now);
      client.events = [_eventOn(laterExamWeek.first.dateKey)];
      final newExam = reopenedDb
          .watchState(
            AppStateKeys.scheduleWeekSnapshot(
              semester,
              laterExamWeek.first.dateKey,
            ),
          )
          .firstWhere((value) => value?.contains('Remote course') ?? false);
      await restarted
          .watch(
            days: current,
            fetchRemote: true,
            operation: SyncOperation(),
            refreshRequestedAt: now,
            fillMissingCurrentTerm: true,
          )
          .take(3)
          .last;
      await newExam;
      final updatedExam = await restarted
          .watch(
            days: laterExamWeek,
            fetchRemote: false,
            operation: SyncOperation(),
          )
          .first;
      expect(updatedExam.snapshot.itemsFor(laterExamWeek.first), hasLength(1));
      expect(client.calls.skip(7), [
        '2026-12-07/2026-12-27',
        '2026-12-28/2027-01-17',
      ]);
    },
  );
}

const event = api.CalendarEvent(
  location: 'Room 101',
  status: '',
  startTime: '08:00',
  endTime: '09:35',
  date: '2026-09-07',
  courseName: 'Remote course',
);

api.CalendarEvent _eventOn(String date) => api.CalendarEvent(
  location: event.location,
  status: event.status,
  startTime: event.startTime,
  endTime: event.endTime,
  date: date,
  courseName: event.courseName,
);

Future<void> _saveAutumnTerm(AppDatabase db) async {
  await db.upsertSemester(
    SemestersCompanion.insert(
      id: '2026-2027-1',
      startDate: '2026-09-12',
      endDate: '2027-02-14',
      startYear: 2026,
      endYear: 2027,
      type: 'fall',
    ),
  );
  await db.setState(
    AppStateKeys.courseCatalogUpdatedAt('2026-2027-1'),
    DateTime(2026, 9, 14).toIso8601String(),
  );
}

Future<void> _saveRoutineCourse(AppDatabase db) => db.upsertCourse(
  CoursesCompanion.insert(
    id: 'routine-course',
    name: 'Routine course',
    chineseName: 'Routine course',
    courseType: 'student',
    semesterId: '2026-2027-1',
    timeAndLocationJson: Value(jsonEncode(['星期一第1节(全周)，六教101'])),
  ),
);

Future<void> _markCourseCatalogFresh(AppDatabase db, DateTime at) =>
    db.setState(
      AppStateKeys.courseCatalogUpdatedAt('2026-2027-1'),
      at.toIso8601String(),
    );

class CalendarFake implements LearningReadApi {
  final calls = <String>[];
  List<api.CalendarEvent> events = const [];
  bool fail = false;
  Object? error;
  Completer<List<api.CalendarEvent>>? pending;
  Completer<List<api.CourseInfo>>? pendingCatalog;
  final started = Completer<void>();

  @override
  Future<List<api.CourseInfo>> getCourseList(
    String semesterID, {
    CourseType courseType = CourseType.student,
    Language? lang,
  }) => pendingCatalog!.future;

  @override
  Future<List<api.CalendarEvent>> getCalendar(
    String startDate,
    String endDate, {
    bool graduate = false,
  }) async {
    calls.add('$startDate/$endDate');
    if (!started.isCompleted) started.complete();
    if (fail) throw StateError('offline');
    if (error != null) throw error!;
    return pending?.future ?? events;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('Unexpected API call: ${invocation.memberName}');
}
