import 'package:flutter_test/flutter_test.dart';
import 'package:learn_y/core/semester/academic_calendar.dart';
import 'package:learn_y/core/semester/teaching_week.dart';

void main() {
  const autumn = AcademicTermDates(
    id: '2026-2027-1',
    start: '2026-09-14',
    end: '2027-01-17',
  );
  const spring = AcademicTermDates(
    id: '2025-2026-2',
    start: '2026-02-25',
    end: '2026-06-28',
  );
  test(
    'maintained autumn has week four on October 8 and changes on Monday',
    () {
      expect(autumn.weekNumberFor(DateTime(2026, 10, 8, 23, 59)), 4);
      expect(autumn.weekNumberFor(DateTime.utc(2026, 10, 8)), 4);
      expect(autumn.weekNumberFor(DateTime(2026, 10, 11)), 4);
      expect(autumn.weekNumberFor(DateTime(2026, 10, 12)), 5);
    },
  );
  test(
    'year rollover continues numbering and respects both term boundaries',
    () {
      expect(autumn.weekNumberFor(DateTime(2026, 9, 13)), isNull);
      expect(autumn.weekNumberFor(DateTime(2026, 9, 14)), 1);
      expect(autumn.weekNumberFor(DateTime(2026, 12, 31)), 16);
      expect(autumn.weekNumberFor(DateTime(2027, 1, 1)), 16);
      expect(autumn.weekNumberFor(DateTime(2027, 1, 4)), 17);
      expect(autumn.weekNumberFor(DateTime(2027, 1, 17, 23)), 18);
      expect(autumn.weekNumberFor(DateTime(2027, 1, 18)), isNull);
      expect(autumn.weekNumberForWeek(DateTime(2027, 1, 18)), isNull);
    },
  );
  test(
    'Wednesday opening belongs to week one without scheduling earlier days',
    () {
      expect(spring.weekNumberFor(DateTime(2026, 2, 23)), isNull);
      expect(spring.weekNumberFor(DateTime(2026, 2, 25)), 1);
      expect(spring.weekNumberFor(DateTime(2026, 3, 1)), 1);
      expect(spring.weekNumberFor(DateTime(2026, 3, 2)), 2);
      expect(spring.weekNumberForWeek(DateTime(2026, 2, 23)), 1);
      expect(spring.weekNumberForWeek(DateTime(2026, 2, 16)), isNull);
    },
  );
  test('a partial final week is included, next week is outside', () {
    const term = AcademicTermDates(
      id: 'test',
      start: '2026-09-16',
      end: '2026-09-23',
    );
    expect(term.weekNumberForWeek(DateTime(2026, 9, 14)), 1);
    expect(term.weekNumberForWeek(DateTime(2026, 9, 27)), 2);
    expect(term.weekNumberFor(DateTime(2026, 9, 27)), isNull);
    expect(term.weekNumberForWeek(DateTime(2026, 9, 28)), isNull);
  });
  test('unknown or reversed dates never invent a week', () {
    for (final term in [
      const AcademicTermDates(id: 'unknown', start: '', end: ''),
      const AcademicTermDates(id: 'missing-end', start: '2026-09-14', end: ''),
      const AcademicTermDates(
        id: 'reversed',
        start: '2026-10-12',
        end: '2026-10-01',
      ),
    ]) {
      expect(term.weekNumberFor(DateTime(2026, 10, 8)), isNull);
      expect(term.weekNumberForWeek(DateTime(2026, 10, 8)), isNull);
    }
    expect(
      teachingWeekNumber(
        date: DateTime(2026, 9, 14),
        semesterStart: DateTime(2026, 9, 14),
      ),
      1,
    );
  });
}
