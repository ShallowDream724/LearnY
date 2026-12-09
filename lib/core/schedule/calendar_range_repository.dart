import 'dart:async';

import '../api/learning_read_api.dart';
import '../database/app_state_keys.dart';
import '../database/database.dart';
import '../semester/academic_calendar.dart';
import '../sync/sync_operation.dart';
import 'schedule_cache_codec.dart';
import 'schedule_models.dart';
import 'schedule_projection.dart';

typedef CalendarRange = ({String start, String end, AcademicTermDates? term});

/// Account-owned calendar transfers shared by visible weeks in the same range.
class CalendarRangeRepository {
  CalendarRangeRepository({
    required this.database,
    required this.apiClient,
    required this.now,
    required this.failureFor,
  });

  static const snapshotScope = 'calendar-v2';
  static const _weeksPerRange = 3;
  final AppDatabase database;
  final LearningReadApi apiClient;
  final DateTime Function() now;
  final ScheduleFailure Function(Object) failureFor;
  final _lifetime = SyncOperation();
  final _requests = <String, _CalendarTransfer>{};
  final _resetRanges = <String>{};
  final _fillingTerms = <String>{};
  final _lastFillRequest = <String, DateTime>{};

  void dispose() => _lifetime.cancel();

  CalendarRange weekRange(List<HomeScheduleDayOption> days) =>
      (start: days.first.dateKey, end: days.last.dateKey, term: null);

  CalendarRange rangeFor(AcademicTermDates term, DateTime visibleWeek) {
    final start = DateTime.parse(term.start);
    final end = DateTime.parse(term.end);
    final firstWeek = scheduleWeekStart(start);
    final offset = (term.weekNumberForWeek(visibleWeek)! - 1) ~/ _weeksPerRange;
    final firstDay = DateTime(
      firstWeek.year,
      firstWeek.month,
      firstWeek.day + offset * _weeksPerRange * 7,
    );
    final lastDay = DateTime(
      firstDay.year,
      firstDay.month,
      firstDay.day + _weeksPerRange * 7 - 1,
    );
    return (
      start: firstDay.isBefore(start)
          ? term.start
          : firstDay.toIso8601String().substring(0, 10),
      end: lastDay.isAfter(end)
          ? term.end
          : lastDay.toIso8601String().substring(0, 10),
      term: term,
    );
  }

  String _legacyRefreshKey(AcademicTermDates term) =>
      AppStateKeys.scheduleWeekRefresh(
        'calendar-term-v1',
        '${term.id}:${term.start}:${term.end}',
      );

  String refreshKey(CalendarRange range) => range.term == null
      ? AppStateKeys.scheduleWeekRefresh(snapshotScope, range.start)
      : AppStateKeys.scheduleWeekRefresh(
          'calendar-range-v1',
          '${range.term!.id}:${range.start}:${range.end}',
        );

  Future<void> reset(CalendarRange range) async {
    final key = refreshKey(range);
    if (_requests[key]?.completedAt != null) _requests.remove(key);
    _resetRanges.add(key);
    await database.deleteState(key);
    final term = range.term;
    if (term != null) _lastFillRequest.remove(_legacyRefreshKey(term));
  }

  Future<HomeScheduleRemoteRefreshState?> readRefreshState(
    CalendarRange range, {
    required bool covered,
  }) async {
    final key = refreshKey(range);
    final raw = await database.getState(key);
    final state = raw == null
        ? null
        : decodeHomeScheduleRemoteRefreshPayload(raw);
    if (state != null) return state;
    final term = range.term;
    if (term == null || !covered || _resetRanges.contains(key)) return null;

    final legacy = await database.getState(_legacyRefreshKey(term));
    final previous = legacy == null
        ? null
        : decodeHomeScheduleRemoteRefreshPayload(legacy);
    return previous?.hasSuccessfulRefresh == true ? previous : null;
  }

  Future<void> refresh(CalendarRange range, {DateTime? requestedAt}) {
    _lifetime.ensureActive();
    final key = refreshKey(range);
    final previous = _requests[key];
    final completedAt = previous?.completedAt;
    if (previous != null &&
        (completedAt == null ||
            (now().difference(completedAt) < const Duration(minutes: 1) &&
                (requestedAt == null || !completedAt.isBefore(requestedAt))))) {
      return previous.future;
    }
    final transfer = _CalendarTransfer();
    _requests[key] = transfer;
    transfer.future = () async {
      try {
        await _refresh(range, key);
      } finally {
        transfer.completedAt = now();
      }
    }();
    return transfer.future;
  }

  void fillCurrentTerm(AcademicTermDates term, DateTime requestedAt) {
    final key = _legacyRefreshKey(term);
    final last = _lastFillRequest[key];
    if (_fillingTerms.contains(key) ||
        (last != null && !requestedAt.isAfter(last))) {
      return;
    }
    _lastFillRequest[key] = requestedAt;
    _fillingTerms.add(key);
    unawaited(_fillMissingRanges(term, key));
  }

  Future<void> _fillMissingRanges(AcademicTermDates term, String key) async {
    try {
      final end = DateTime.parse(term.end);
      for (
        var week = scheduleWeekStart(DateTime.parse(term.start));
        !week.isAfter(end);
        week = DateTime(week.year, week.month, week.day + _weeksPerRange * 7)
      ) {
        _lifetime.ensureActive();
        final range = rangeFor(term, week);
        final covered = await _hasCoverage(range);
        final current = now();
        final today = DateTime(current.year, current.month, current.day);
        if (covered && DateTime.parse(range.end).isBefore(today)) continue;

        final state = await readRefreshState(range, covered: covered);
        if (state != null) {
          final age = current.difference(state.lastAttemptAt);
          if (!state.hasSuccessfulRefresh && age < scheduleRemoteRetryBackoff) {
            return;
          }
          if (covered &&
              state.hasSuccessfulRefresh &&
              age < scheduleRemoteRefreshInterval) {
            continue;
          }
        }
        await refresh(range);
      }
    } catch (_) {
      // A prefetched week never holds the visible result open. The next app
      // opening can pick up the remaining ranges after a transport failure.
    } finally {
      _fillingTerms.remove(key);
    }
  }

  Future<bool> _hasCoverage(CalendarRange range) async {
    final end = DateTime.parse(range.end);
    for (
      var week = scheduleWeekStart(DateTime.parse(range.start));
      !week.isAfter(end);
      week = DateTime(week.year, week.month, week.day + 7)
    ) {
      final days = buildHomeScheduleDays(week);
      final cached = await _readWeek(days, range.term);
      if (cached == null ||
          days
              .where(
                (day) =>
                    day.dateKey.compareTo(range.start) >= 0 &&
                    day.dateKey.compareTo(range.end) <= 0,
              )
              .any(
                (day) => !cached.authoritativeDateKeys.contains(day.dateKey),
              )) {
        return false;
      }
    }
    return true;
  }

  Future<HomeScheduleSnapshot?> _readWeek(
    List<HomeScheduleDayOption> days,
    AcademicTermDates? term,
  ) async {
    final raw = await database.getState(
      AppStateKeys.scheduleWeekSnapshot(snapshotScope, days.first.dateKey),
    );
    if (raw == null) return null;
    return decodeHomeScheduleSnapshotCachePayload(
      semesterId: snapshotScope,
      days: days,
      raw: raw,
      legacyAuthoritativeDateKeys: days
          .where((day) => term == null || term.contains(day.date))
          .map((day) => day.dateKey),
    );
  }

  Future<void> _refresh(CalendarRange range, String key) async {
    try {
      final events = await apiClient.getCalendar(range.start, range.end);
      _lifetime.ensureActive();
      await database.transaction(() async {
        final start = DateTime.parse(range.start);
        final end = DateTime.parse(range.end);
        for (
          var week = range.term == null ? start : scheduleWeekStart(start);
          !week.isAfter(end);
          week = DateTime(week.year, week.month, week.day + 7)
        ) {
          _lifetime.ensureActive();
          final days = buildHomeScheduleDays(week);
          final snapshotKey = AppStateKeys.scheduleWeekSnapshot(
            snapshotScope,
            days.first.dateKey,
          );
          final cached = await _readWeek(days, range.term);
          final coveredDays = days.where(
            (day) => !day.date.isBefore(start) && !day.date.isAfter(end),
          );
          final remote = buildHomeScheduleSnapshotFromCalendarEvents(
            days: coveredDays.toList(),
            events: events,
          );
          // Keep earlier events when the registrar returns an empty week.
          final replaceItems = hasScheduleItems(remote);
          final retained = HomeScheduleSnapshot(
            days: days,
            authoritativeDateKeys: {
              ...?cached?.authoritativeDateKeys,
              ...remote.authoritativeDateKeys,
            },
            itemsByDateKey: {
              for (final day in days)
                day.dateKey:
                    replaceItems &&
                        remote.authoritativeDateKeys.contains(day.dateKey)
                    ? remote.itemsFor(day)
                    : cached?.itemsFor(day) ?? [],
            },
          );
          await database.setState(
            snapshotKey,
            encodeHomeScheduleSnapshotCachePayload(
              semesterId: snapshotScope,
              snapshot: retained,
            ),
          );
        }
        await _saveRefresh(key, true);
        _lifetime.ensureActive();
      });
    } on SyncCancelled {
      rethrow;
    } catch (error) {
      _lifetime.ensureActive();
      await database.transaction(() async {
        _lifetime.ensureActive();
        await _saveRefresh(key, false, failureFor(error));
        _lifetime.ensureActive();
      });
      rethrow;
    }
  }

  Future<void> _saveRefresh(
    String key,
    bool success, [
    ScheduleFailure? failure,
  ]) => database.setState(
    key,
    encodeHomeScheduleRemoteRefreshPayload(
      HomeScheduleRemoteRefreshState(
        semesterId: snapshotScope,
        lastAttemptAt: now(),
        hasSuccessfulRefresh: success,
        failure: failure,
      ),
    ),
  );
}

class _CalendarTransfer {
  DateTime? completedAt;
  late final Future<void> future;
}
