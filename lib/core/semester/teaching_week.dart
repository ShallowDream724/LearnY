/// Week one is the Monday–Sunday week containing the first teaching date.
/// Civil dates use UTC solely for arithmetic, independent of time-of-day/DST.
int? teachingWeekNumber({
  required DateTime date,
  required DateTime semesterStart,
  DateTime? semesterEnd,
}) {
  final day = _day(date);
  final start = _day(semesterStart);
  final end = semesterEnd == null ? null : _day(semesterEnd);
  if (day.isBefore(start) ||
      (end != null && (end.isBefore(start) || day.isAfter(end)))) {
    return null;
  }
  return day.difference(_monday(start)).inDays ~/ 7 + 1;
}

/// A partial opening/closing week belongs to the term if the week overlaps it.
int? teachingWeekNumberForWeek({
  required DateTime date,
  required DateTime semesterStart,
  required DateTime semesterEnd,
}) {
  final start = _day(semesterStart);
  final end = _day(semesterEnd);
  final monday = _monday(_day(date));
  if (end.isBefore(start) ||
      monday.add(const Duration(days: 6)).isBefore(start) ||
      monday.isAfter(end)) {
    return null;
  }
  return teachingWeekNumber(
    date: monday.isBefore(start) ? start : monday,
    semesterStart: start,
    semesterEnd: end,
  );
}

DateTime _day(DateTime date) => DateTime.utc(date.year, date.month, date.day);
DateTime _monday(DateTime date) =>
    date.subtract(Duration(days: date.weekday - DateTime.monday));
