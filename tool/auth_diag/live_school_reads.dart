import 'package:dio/dio.dart';
import 'package:learn_y/core/api/enums.dart';
import 'package:learn_y/core/api/learning_read_api.dart';
import 'package:learn_y/core/api/models.dart';
import 'package:learn_y/core/api/registrar_calendar_api.dart';
import 'package:learn_y/core/schedule/schedule_projection.dart';
import 'package:learn_y/core/utils/china_time.dart';

typedef SchoolReadReport =
    void Function(
      String stage,
      String status,
      Stopwatch clock, [
      Map<String, Object?>? fields,
    ]);

enum RegistrarReadOutcome { completed, needsAuthorization }

Future<RegistrarReadOutcome> runSchoolReadChecks(
  LearningReadApi api,
  Stopwatch loginClock,
  SchoolReadReport report, {
  DateTime? now,
  bool Function()? sawIdentityRedirect,
}) async {
  final semester = await _read(
    'currentSemester',
    api.getCurrentSemester,
    report,
  );
  if (semester != null) {
    report('login', 'confirmedBySemesterRead', loginClock);
    final courses = await _read(
      'currentCourses',
      () => api.getCourseList(semester.id),
      report,
      counts: (items) => {'count': items.length},
    );
    if (courses == null || courses.isEmpty) {
      report('courseFiles', 'noCourseSample', Stopwatch());
      report('courseHomework', 'noCourseSample', Stopwatch());
    } else {
      final candidates = courses.take(6);
      await _sampleCourseItems(
        'courseFiles',
        candidates,
        api.getFileList,
        report,
      );
      await _sampleCourseItems(
        'courseHomework',
        candidates,
        api.getHomeworkList,
        report,
      );
    }
  }

  return runRegistrarReadChecks(
    api,
    report,
    now: now,
    sawIdentityRedirect: sawIdentityRedirect,
  );
}

Future<RegistrarReadOutcome> runRegistrarReadChecks(
  LearningReadApi api,
  SchoolReadReport report, {
  DateTime? now,
  bool Function()? sawIdentityRedirect,
}) async {
  final week = buildHomeScheduleDays(
    scheduleWeekStart(asChinaWallClock(now ?? DateTime.now())),
  );
  var needsAuthorization = false;
  for (final (stage, first, last) in [
    (
      'registrarCurrentWeek',
      week.first.dateKey.replaceAll('-', ''),
      week.last.dateKey.replaceAll('-', ''),
    ),
    ('registrarJanuary04To10', '20270104', '20270110'),
    ('registrarJanuary11To17', '20270111', '20270117'),
  ]) {
    final clock = Stopwatch();
    if (needsAuthorization) {
      report(stage, 'waitingForRegistrarAuthorization', clock);
      continue;
    }
    clock.start();
    try {
      final events = await api.getCalendar(first, last);
      report(stage, 'ok', clock, summarizeCalendar(events));
    } catch (error) {
      final needsInteraction =
          sawIdentityRedirect?.call() == true ||
          (error is RegistrarException &&
              error.failure == RegistrarFailure.identityVerification) ||
          (error is ApiError &&
              error.reason == FailReason.identityVerificationRequired);
      needsAuthorization =
          needsInteraction ||
          (error is RegistrarException &&
              error.failure == RegistrarFailure.authorization);
      report(
        stage,
        needsInteraction ? 'manualVerificationRequired' : 'failed',
        clock,
        _describeReadFailure(error),
      );
    }
  }
  return needsAuthorization
      ? RegistrarReadOutcome.needsAuthorization
      : RegistrarReadOutcome.completed;
}

Future<void> _sampleCourseItems<T>(
  String stage,
  Iterable<CourseInfo> courses,
  Future<List<T>> Function(String courseId) read,
  SchoolReadReport report,
) async {
  final clock = Stopwatch()..start();
  var sampled = 0;
  var count = 0;
  try {
    for (final course in courses) {
      sampled++;
      count = (await read(course.id)).length;
      if (count > 0) break;
    }
    report(stage, 'ok', clock, {'count': count, 'coursesSampled': sampled});
  } catch (error) {
    report(stage, 'failed', clock, {
      ..._describeReadFailure(error),
      'coursesSampled': sampled,
    });
  }
}

Future<T?> _read<T>(
  String stage,
  Future<T> Function() action,
  SchoolReadReport report, {
  Map<String, int> Function(T)? counts,
}) async {
  final clock = Stopwatch()..start();
  try {
    final result = await action();
    report(stage, 'ok', clock, counts?.call(result));
    return result;
  } catch (error) {
    report(stage, 'failed', clock, _describeReadFailure(error));
    return null;
  }
}

Map<String, Object?> _describeReadFailure(Object error) => switch (error) {
  RegistrarException(:final failure) => {'reason': failure.name},
  ApiError(:final reason) => {'reason': reason.name},
  DioException(:final type, :final response) => {
    'transport': type.name,
    'httpStatus': response?.statusCode,
  },
  _ => {'reason': 'unknown'},
};

Map<String, int> summarizeCalendar(List<CalendarEvent> events) {
  // The school's numeric `fl` meanings are unverified. Count a literal label
  // if present. Dates, titles, rooms, and times do not establish the category.
  final exams = events.where((event) => event.status.trim() == '考试');
  return {
    'count': events.length,
    'rowsWithClassification': events
        .where((event) => event.status.trim().isNotEmpty)
        .length,
    'rowsExplicitlyLabeledExam': exams.length,
    'explicitExamRowsWithBothTimes': exams
        .where(
          (event) =>
              event.startTime.trim().isNotEmpty &&
              event.endTime.trim().isNotEmpty,
        )
        .length,
    'explicitExamRowsWithLocation': exams
        .where((event) => event.location.trim().isNotEmpty)
        .length,
  };
}
