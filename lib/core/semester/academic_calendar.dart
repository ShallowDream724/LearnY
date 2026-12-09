import '../database/database.dart';
import 'teaching_week.dart';

/// Inclusive calendar dates, separate from the user's selected Learn semester.
class AcademicTermDates {
  const AcademicTermDates({
    required this.id,
    required this.start,
    required this.end,
    this.examStart,
    this.examEnd,
  });
  final String id;
  final String start;
  final String end;
  final String? examStart;
  final String? examEnd;

  int? weekNumberFor(DateTime date) {
    final first = DateTime.tryParse(start);
    final last = DateTime.tryParse(end);
    if (first == null || last == null) return null;
    return teachingWeekNumber(
      date: date,
      semesterStart: first,
      semesterEnd: last,
    );
  }

  int? weekNumberForWeek(DateTime date) {
    final first = DateTime.tryParse(start);
    final last = DateTime.tryParse(end);
    if (first == null || last == null) return null;
    return teachingWeekNumberForWeek(
      date: date,
      semesterStart: first,
      semesterEnd: last,
    );
  }

  bool contains(DateTime date) =>
      !date.isBefore(DateTime.parse(start)) &&
      !date.isAfter(DateTime.parse(end));

  bool isExamDate(DateTime date) => _examRangeOverlaps(date, date);

  bool hasExamWeek(DateTime date) => _examRangeOverlaps(
    DateTime(date.year, date.month, date.day - date.weekday + 1),
    DateTime(date.year, date.month, date.day - date.weekday + 7),
  );

  bool _examRangeOverlaps(DateTime firstDay, DateTime lastDay) {
    final firstExam = DateTime.tryParse(examStart ?? '');
    final lastExam = DateTime.tryParse(examEnd ?? '');
    if (firstExam == null || lastExam == null || lastExam.isBefore(firstExam)) {
      return false;
    }
    final first = DateTime(firstDay.year, firstDay.month, firstDay.day);
    final last = DateTime(lastDay.year, lastDay.month, lastDay.day);
    return !last.isBefore(firstExam) && !first.isAfter(lastExam);
  }
}

class AcademicCalendar {
  const AcademicCalendar({this.supplement = const []});
  final List<AcademicTermDates> supplement;

  AcademicTermDates? datesFor(Semester semester) {
    final maintained = supplement
        .where((term) => term.id == semester.id)
        .firstOrNull;
    // Learn's semester activation window is not a teaching calendar. An
    // unmaintained term remains unknown instead of shifting all course weeks.
    final start = _date(maintained?.start);
    final end = _date(maintained?.end);
    if (start == null || end == null || end.isBefore(start)) return null;
    return AcademicTermDates(
      id: semester.id,
      start: _key(start),
      end: _key(end),
      examStart: maintained?.examStart,
      examEnd: maintained?.examEnd,
    );
  }

  AcademicTermDates? termOn(DateTime date, Iterable<Semester> semesters) {
    final matches = semesters
        .map(datesFor)
        .whereType<AcademicTermDates>()
        .where(
          (term) => term.contains(DateTime(date.year, date.month, date.day)),
        )
        .toList();
    return matches.length == 1 ? matches.single : null;
  }

  static DateTime? _date(String? value) {
    final parsed = DateTime.tryParse(value ?? '');
    return parsed == null
        ? null
        : DateTime(parsed.year, parsed.month, parsed.day);
  }

  static String _key(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
}
