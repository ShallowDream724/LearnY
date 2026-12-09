import 'dart:async';

import 'package:dio/dio.dart';

import '../api/enums.dart';
import '../api/learning_read_api.dart';
import '../api/models.dart' as api;
import '../api/registrar_calendar_api.dart';
import '../database/app_state_keys.dart';
import '../database/database.dart';
import '../sync/sync_operation.dart';
import '../semester/academic_calendar.dart';
import '../courses/course_catalog_repository.dart';
import 'schedule_cache_codec.dart';
import 'calendar_range_repository.dart';
import 'schedule_models.dart';
import 'schedule_projection.dart';
import 'semester_schedule_cache.dart' show parseCourseSchedule;

class ScheduleRepository {
  // The v1 cache codec names this field semesterId; the calendar now has one
  // date-based scope, independent of the selected Learn semester.
  static const calendarCacheScope = CalendarRangeRepository.snapshotScope;
  ScheduleRepository({
    required AppDatabase database,
    required LearningReadApi apiClient,
    DateTime Function()? now,
    this.academicCalendar = const AcademicCalendar(),
    CourseCatalogRepository? courseCatalog,
  }) : _database = database,
       _apiClient = apiClient,
       _now = now ?? DateTime.now,
       _courseCatalog =
           courseCatalog ??
           CourseCatalogRepository(database: database, apiClient: apiClient);

  final AppDatabase _database;
  final LearningReadApi _apiClient;
  final DateTime Function() _now;
  final AcademicCalendar academicCalendar;
  final CourseCatalogRepository _courseCatalog;
  late final _calendarRanges = CalendarRangeRepository(
    database: _database,
    apiClient: _apiClient,
    now: _now,
    failureFor: _failureFor,
  );

  void dispose() => _calendarRanges.dispose();

  AcademicTermDates? _termForDays(
    List<HomeScheduleDayOption> days,
    List<Semester> semesters,
  ) {
    final terms = semesters
        .map(academicCalendar.datesFor)
        .whereType<AcademicTermDates>()
        .where((term) => days.any((day) => term.contains(day.date)))
        .toList();
    return terms.length == 1 ? terms.single : null;
  }

  Stream<ScheduleState> watch({
    required List<HomeScheduleDayOption> days,
    required bool fetchRemote,
    required SyncOperation operation,
    DateTime? refreshRequestedAt,
    bool fillMissingCurrentTerm = false,
  }) async* {
    const semesterId = calendarCacheScope;
    var displayed = emptyScheduleSnapshot(days);
    var hasCalendarData = false;
    var routineChecked = false;
    ScheduleFailure? routineFailure;
    final snapshotKey = AppStateKeys.scheduleWeekSnapshot(
      semesterId,
      days.first.dateKey,
    );
    try {
      final lastSaved = await _database.getState(snapshotKey);
      if (lastSaved != null) {
        final existing = decodeHomeScheduleSnapshotCachePayload(
          semesterId: semesterId,
          days: days,
          raw: lastSaved,
        );
        if (existing != null) {
          displayed = existing;
          hasCalendarData = true;
        }
      }
      await for (final storedCourses in _database.watchScheduleCourses()) {
        var courses = storedCourses;
        operation.ensureActive();
        final semesters = await _database.getAllSemesters();
        final term = _termForDays(days, semesters);
        final range = term == null
            ? _calendarRanges.weekRange(days)
            : _calendarRanges.rangeFor(term, days.first.date);
        var withdrawn = {
          for (final semester in semesters)
            semester.id: await _courseCatalog.withdrawnCourseIdsByName(
              semester.id,
            ),
        };
        final local = await _routineSnapshot(days, semesters, courses);
        final raw = await _database.getState(snapshotKey);
        // Pre-v3 calendar-v2 snapshots were only written after a successful
        // range query, so their request bounds recover authoritative empty days.
        var cached = raw == null
            ? await _legacySnapshot(days, semesters)
            : decodeHomeScheduleSnapshotCachePayload(
                semesterId: semesterId,
                days: days,
                raw: raw,
                legacyAuthoritativeDateKeys: days
                    .where((day) => term == null || term.contains(day.date))
                    .map((day) => day.dateKey),
              );
        if (cached != null) {
          final normalized = encodeHomeScheduleSnapshotCachePayload(
            semesterId: semesterId,
            snapshot: cached,
          );
          if (normalized != raw) {
            await _database.transaction(() async {
              operation.ensureActive();
              if (await _database.getState(snapshotKey) == raw) {
                await _database.setState(snapshotKey, normalized);
              }
              operation.ensureActive();
            });
          }
        }
        final authoritativeDates =
            cached?.authoritativeDateKeys ?? const <String>{};
        final covered = days
            .where((day) => term == null || term.contains(day.date))
            .every((day) => authoritativeDates.contains(day.dateKey));
        var refreshState = await _calendarRanges.readRefreshState(
          range,
          covered: covered,
        );
        if (term != null &&
            !covered &&
            refreshState?.hasSuccessfulRefresh == true) {
          refreshState = null;
        }
        operation.ensureActive();

        var fallback = local;
        displayed = cached == null
            ? fallback
            : _reconcile(
                _linkCourses(cached, semesters, courses, withdrawn),
                fallback,
                withdrawn,
              );
        hasCalendarData = cached != null || fallback.hasRoutineData;
        final explicitlyRequested =
            refreshRequestedAt != null &&
            (refreshState == null ||
                refreshState.lastAttemptAt.millisecondsSinceEpoch <
                    refreshRequestedAt.millisecondsSinceEpoch);
        final shouldRefresh =
            fetchRemote &&
            (explicitlyRequested ||
                shouldFetchHomeScheduleRemoteSnapshot(
                  semesterId: semesterId,
                  cachedSnapshot: cached,
                  localSnapshot: local,
                  refreshState: refreshState,
                  now: _now(),
                ));
        final previousFailure =
            refreshState?.semesterId == semesterId &&
            refreshState?.hasSuccessfulRefresh == false;
        yield ScheduleState(
          snapshot: displayed,
          hasCalendarData: hasCalendarData,
          failure:
              routineFailure ??
              (!shouldRefresh && previousFailure
                  ? refreshState?.failure ?? ScheduleFailure.network
                  : null),
        );
        final catalogs = fetchRemote && !routineChecked
            ? await _staleCatalogs(days, semesters)
            : const <String>[];
        routineChecked = true;
        if (!shouldRefresh && catalogs.isEmpty) continue;

        var calendarFailure = previousFailure
            ? refreshState?.failure ?? ScheduleFailure.network
            : null;
        if (shouldRefresh) {
          operation.ensureActive();
          yield ScheduleState(
            snapshot: displayed,
            hasCalendarData: hasCalendarData,
            isRefreshing: true,
          );
          try {
            // The shared campus session may be recovering for another date range.
            // Its HTTP requests own timeouts; abandoning this future would leave
            // authentication running after the UI had already reported failure.
            await _calendarRanges.refresh(
              range,
              requestedAt: refreshRequestedAt,
            );
            operation.ensureActive();
            final raw = await _database.getState(snapshotKey);
            final remote = raw == null
                ? emptyScheduleSnapshot(days)
                : decodeHomeScheduleSnapshotCachePayload(
                        semesterId: semesterId,
                        days: days,
                        raw: raw,
                      ) ??
                      emptyScheduleSnapshot(days);
            operation.ensureActive();
            cached = remote;
            displayed = _reconcile(
              _linkCourses(remote, semesters, courses, withdrawn),
              fallback,
              withdrawn,
            );
            hasCalendarData = true;
            calendarFailure = null;
            if (fillMissingCurrentTerm &&
                term != null &&
                refreshRequestedAt != null &&
                term.contains(_today())) {
              _calendarRanges.fillCurrentTerm(term, refreshRequestedAt);
            }
          } on SyncCancelled {
            return;
          } catch (error) {
            operation.ensureActive();
            calendarFailure = _failureFor(error);
          }
        }
        if (catalogs.isNotEmpty) {
          // Render the registrar result before checking the Learn roster.
          yield ScheduleState(
            snapshot: displayed,
            hasCalendarData: hasCalendarData,
            isRefreshing: true,
          );
          routineFailure = null;
          for (final semesterId in catalogs) {
            try {
              await _courseCatalog.refresh(semesterId, operation);
            } on SyncCancelled {
              return;
            } catch (error) {
              routineFailure = _failureFor(error);
            }
          }
          operation.ensureActive();
          courses = await _database.getAllCourses();
          withdrawn = {
            for (final semester in semesters)
              semester.id: await _courseCatalog.withdrawnCourseIdsByName(
                semester.id,
              ),
          };
          fallback = await _routineSnapshot(days, semesters, courses);
          displayed = cached == null
              ? fallback
              : _reconcile(
                  _linkCourses(cached, semesters, courses, withdrawn),
                  fallback,
                  withdrawn,
                );
          hasCalendarData = cached != null || fallback.hasRoutineData;
        }
        operation.ensureActive();
        yield ScheduleState(
          snapshot: displayed,
          hasCalendarData: hasCalendarData,
          failure: calendarFailure ?? routineFailure,
        );
      }
    } on SyncCancelled {
      return;
    } catch (_) {
      if (!operation.isActive) return;
      yield ScheduleState(
        snapshot: displayed,
        hasCalendarData: hasCalendarData,
        failure: ScheduleFailure.storage,
      );
    }
  }

  Future<void> resetRemoteRefresh(String firstDay) async {
    final days = buildHomeScheduleDays(DateTime.parse(firstDay));
    final semesters = await _database.getAllSemesters();
    final term = _termForDays(days, semesters);
    await _calendarRanges.reset(
      term == null
          ? _calendarRanges.weekRange(days)
          : _calendarRanges.rangeFor(term, days.first.date),
    );
    for (final semester in semesters) {
      final bounds = academicCalendar.datesFor(semester);
      if (bounds != null && days.any((day) => bounds.contains(day.date))) {
        await _database.deleteState(
          AppStateKeys.courseCatalogUpdatedAt(semester.id),
        );
      }
    }
  }

  Future<List<String>> _staleCatalogs(
    List<HomeScheduleDayOption> days,
    List<Semester> semesters,
  ) async {
    final stale = <String>[];
    for (final semester in semesters) {
      final bounds = academicCalendar.datesFor(semester);
      if (bounds == null || !days.any((day) => bounds.contains(day.date))) {
        continue;
      }
      final lastSync = DateTime.tryParse(
        await _database.getState(
              AppStateKeys.courseCatalogUpdatedAt(semester.id),
            ) ??
            '',
      );
      if (lastSync == null ||
          _now().difference(lastSync) >= const Duration(minutes: 15)) {
        stale.add(semester.id);
      }
    }
    return stale;
  }

  Future<HomeScheduleSnapshot> _routineSnapshot(
    List<HomeScheduleDayOption> days,
    List<Semester> semesters,
    List<Course> courses,
  ) async {
    var snapshot = emptyScheduleSnapshot(days);
    for (final semester in semesters) {
      final bounds = academicCalendar.datesFor(semester);
      if (bounds == null || !days.any((day) => bounds.contains(day.date))) {
        continue;
      }
      final enrolled = courses
          .where((course) => course.semesterId == semester.id)
          .toList();
      if (enrolled.isEmpty &&
          await _database.getState(
                AppStateKeys.courseCatalogUpdatedAt(semester.id),
              ) ==
              null) {
        continue;
      }
      final routine = buildHomeScheduleSnapshotFromCachedCourses(
        days: days,
        courses: enrolled,
        semesterStartDate: bounds.start,
        semesterEndDate: bounds.end,
        isExamDate: bounds.isExamDate,
      );
      final unassigned = <UnscheduledCourse>[];
      for (final course in enrolled) {
        final unresolved = parseCourseSchedule(
          course.timeAndLocationJson,
        ).unresolved;
        if (unresolved.isNotEmpty) {
          unassigned.add(
            UnscheduledCourse(
              semesterId: semester.id,
              courseId: course.id,
              courseName: course.chineseName.isNotEmpty
                  ? course.chineseName
                  : course.name,
              details: unresolved,
            ),
          );
        }
      }
      snapshot = mergeHomeScheduleSnapshots(
        primary: snapshot,
        fallback: HomeScheduleSnapshot(
          days: days,
          itemsByDateKey: routine.itemsByDateKey,
          hasRoutineData: routine.hasRoutineData,
          unscheduledCourses: unassigned,
        ),
      );
    }
    return snapshot;
  }

  HomeScheduleSnapshot _reconcile(
    HomeScheduleSnapshot calendar,
    HomeScheduleSnapshot routine,
    Map<String, Map<String, String>> withdrawn,
  ) {
    return reconcileScheduleSources(
      calendar: calendar,
      routine: routine,
      withdrawnCourseIds: {
        for (final semester in withdrawn.values) ...semester.values,
      },
      today: _today(),
    );
  }

  DateTime _today() {
    final now = _now();
    return DateTime(now.year, now.month, now.day);
  }

  HomeScheduleSnapshot _linkCourses(
    HomeScheduleSnapshot snapshot,
    List<Semester> semesters,
    List<Course> courses,
    Map<String, Map<String, String>> withdrawn,
  ) {
    final linked = <String, List<TodayScheduleItem>>{};
    for (final day in snapshot.days) {
      final termId = academicCalendar.termOn(day.date, semesters)?.id;
      final ids = uniqueCourseIdsByName(
        courses.where((course) => course.semesterId == termId).toList(),
      );
      linked[day.dateKey] = [
        for (final item in snapshot.itemsFor(day))
          TodayScheduleItem(
            courseId:
                ids[item.courseName.trim()] ??
                item.courseId ??
                withdrawn[termId]?[item.courseName.trim()],
            courseName: item.courseName,
            startTime: item.startTime,
            endTime: item.endTime,
            location: item.location,
            source: item.source,
            isExam: item.isExam,
            endTimeInferred: item.endTimeInferred,
            periodLabel: item.periodLabel,
          ),
      ];
    }
    return HomeScheduleSnapshot(
      days: snapshot.days,
      itemsByDateKey: linked,
      authoritativeDateKeys: snapshot.authoritativeDateKeys,
      hasRoutineData: snapshot.hasRoutineData,
      unscheduledCourses: snapshot.unscheduledCourses,
    );
  }

  Future<HomeScheduleSnapshot?> _legacySnapshot(
    List<HomeScheduleDayOption> days,
    List<Semester> semesters,
  ) async {
    HomeScheduleSnapshot? result;
    for (final key in [
      AppStateKeys.homeScheduleSnapshot,
      for (final semester in semesters)
        AppStateKeys.scheduleWeekSnapshot(semester.id, days.first.dateKey),
    ]) {
      final raw = await _database.getState(key);
      if (raw == null) continue;
      final snapshot = decodeHomeScheduleSnapshotCachePayload(
        days: days,
        raw: raw,
      );
      if (snapshot == null) continue;
      result = result == null
          ? snapshot
          : mergeHomeScheduleSnapshots(primary: result, fallback: snapshot);
    }
    return result;
  }

  ScheduleFailure _failureFor(Object error) {
    if (error is TimeoutException) return ScheduleFailure.timeout;
    if (error is DioException &&
        const {
          DioExceptionType.connectionTimeout,
          DioExceptionType.sendTimeout,
          DioExceptionType.receiveTimeout,
        }.contains(error.type)) {
      return ScheduleFailure.timeout;
    }
    if (error is RegistrarException) {
      return switch (error.failure) {
        RegistrarFailure.identityVerification =>
          ScheduleFailure.identityVerification,
        RegistrarFailure.authorization =>
          ScheduleFailure.registrarAuthorization,
        RegistrarFailure.campusAccess => ScheduleFailure.campusAccess,
        RegistrarFailure.invalidCalendar => ScheduleFailure.invalidCalendar,
        RegistrarFailure.ticket ||
        RegistrarFailure.recoveryDeferred ||
        RegistrarFailure.unavailable => ScheduleFailure.registrarUnavailable,
      };
    }
    if (error is api.ApiError &&
        (error.reason == FailReason.notLoggedIn ||
            error.reason == FailReason.noCredential)) {
      return ScheduleFailure.sessionExpired;
    }
    return ScheduleFailure.network;
  }
}
