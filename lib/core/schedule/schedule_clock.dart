final _clockPattern = RegExp(
  r'(?:^|[^0-9])([0-9]{1,2})[:：]([0-9]{2})(?![0-9])',
);

/// Calendar times sort chronologically as strings after normalizing to HH:mm.
/// Preserve other values for the timetable's untimed-event fallback.
String normalizeScheduleClock(String raw) {
  final value = raw.trim();
  final clock = _clockPattern.firstMatch(value);
  if (clock == null) return value;
  return '${clock[1]!.padLeft(2, '0')}:${clock[2]}';
}
