import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learn_y/core/api/enums.dart';
import 'package:learn_y/core/api/learning_read_api.dart';
import 'package:learn_y/core/api/models.dart';
import 'package:learn_y/core/api/registrar_calendar_api.dart';
import 'package:learn_y/core/api/urls.dart' as urls;

import 'live_school_check.dart' as live_check;
import 'live_school_reads.dart';

void main() {
  test(
    'requires an official identity redirect before confirming second factor',
    () {
      final check = Uri.parse(urls.idLoginCheck());
      expect(
        live_check.isDoubleAuthRedirect(check, '/b/doubleAuth/personal/verify'),
        isTrue,
      );
      for (final location in [
        null,
        '/do/off/ui/auth/login/form/learn',
        'https://example.test/b/doubleAuth/personal/verify',
        'https://id.tsinghua.edu.cn:8443/b/doubleAuth/personal/verify',
        'javascript:void(0)',
      ]) {
        expect(live_check.isDoubleAuthRedirect(check, location), isFalse);
      }
      expect(
        live_check.isDoubleAuthRedirect(
          Uri.parse(urls.idLogin()),
          '/b/doubleAuth/personal/verify',
        ),
        isFalse,
      );
    },
  );

  test('reports only counts for calendar rows with an explicit exam label', () {
    final summary = summarizeCalendar([
      _event(status: '考试', start: '09:00', end: '11:00', room: 'secret-room'),
      _event(status: ' 考试 ', start: '09:00'),
      _event(status: '2', start: '09:00', end: '11:00', room: 'secret-room'),
      _event(status: ''),
    ]);
    expect(summary, {
      'count': 4,
      'rowsWithClassification': 3,
      'rowsExplicitlyLabeledExam': 2,
      'explicitExamRowsWithBothTimes': 1,
      'explicitExamRowsWithLocation': 1,
    });
  });

  test(
    'stops later calendar windows at the same school verification gate',
    () async {
      final api = _SchoolReadApi(
        const RegistrarException(RegistrarFailure.identityVerification),
      );
      final statuses = <String, String>{};
      await runSchoolReadChecks(
        api,
        Stopwatch(),
        (stage, status, clock, [fields]) => statuses[stage] = status,
        now: DateTime.utc(2026, 12, 6, 16),
      );

      expect(api.calendarWindows, [('20261207', '20261213')]);
      expect(statuses, {
        'currentSemester': 'ok',
        'login': 'confirmedBySemesterRead',
        'currentCourses': 'ok',
        'courseFiles': 'noCourseSample',
        'courseHomework': 'noCourseSample',
        'registrarCurrentWeek': 'manualVerificationRequired',
        'registrarJanuary04To10': 'waitingForRegistrarAuthorization',
        'registrarJanuary11To17': 'waitingForRegistrarAuthorization',
      });
    },
  );

  test(
    'still checks both exam weeks after a current-week connection timeout',
    () async {
      final api = _SchoolReadApi(
        DioException(
          requestOptions: RequestOptions(path: 'https://example.test/private'),
          type: DioExceptionType.connectionTimeout,
        ),
      );
      final reports = <String, Map<String, Object?>>{};
      await runSchoolReadChecks(
        api,
        Stopwatch(),
        (stage, status, clock, [fields]) =>
            reports[stage] = {'status': status, ...?fields},
        now: DateTime.utc(2026, 12, 6, 16),
      );

      expect(api.calendarWindows, [
        ('20261207', '20261213'),
        ('20270104', '20270110'),
        ('20270111', '20270117'),
      ]);
      expect(reports['registrarCurrentWeek'], {
        'status': 'failed',
        'transport': 'connectionTimeout',
        'httpStatus': null,
      });
      expect(reports['registrarJanuary04To10']?['count'], 0);
      expect(reports['registrarJanuary11To17']?['count'], 0);
    },
  );

  test('samples files and homework independently within six courses', () async {
    final api = _SchoolReadApi(
      const RegistrarException(RegistrarFailure.authorization),
      includeCourses: true,
    );
    final counts = <String, Map<String, Object?>?>{};
    await runSchoolReadChecks(
      api,
      Stopwatch(),
      (stage, status, clock, [fields]) => counts[stage] = fields,
    );

    expect(api.fileSamples, ['1', '2', '3']);
    expect(api.homeworkSamples, ['1', '2', '3', '4', '5', '6']);
    expect(counts['courseFiles'], {'count': 1, 'coursesSampled': 3});
    expect(counts['courseHomework'], {
      'count': 0,
      'coursesSampled': 6,
      'withDescription': 0,
    });
  });
}

class _SchoolReadApi implements LearningReadApi {
  _SchoolReadApi(this.firstCalendarFailure, {this.includeCourses = false});

  final Object firstCalendarFailure;
  final bool includeCourses;
  final fileSamples = <String>[];
  final homeworkSamples = <String>[];
  final calendarWindows = <(String, String)>[];

  @override
  Future<SemesterInfo> getCurrentSemester() async => const SemesterInfo(
    id: 'sample',
    startDate: '2026-09-14',
    endDate: '2027-01-17',
    startYear: 2026,
    endYear: 2027,
    type: SemesterType.fall,
  );

  @override
  Future<List<CourseInfo>> getCourseList(
    String semesterID, {
    CourseType courseType = CourseType.student,
    Language? lang,
  }) async => [
    if (includeCourses)
      for (var i = 1; i <= 7; i++)
        CourseInfo(
          id: '$i',
          name: '',
          chineseName: '',
          englishName: '',
          timeAndLocation: [],
          url: '',
          teacherName: '',
          teacherNumber: '',
          courseNumber: '',
          courseIndex: i,
          courseType: courseType,
        ),
  ];

  @override
  Future<List<CourseFile>> getFileList(
    String courseID, {
    CourseType courseType = CourseType.student,
  }) async {
    fileSamples.add(courseID);
    return [if (courseID == '3') _SampleFile()];
  }

  @override
  Future<List<Homework>> getHomeworkList(
    String courseID, {
    CourseType courseType = CourseType.student,
  }) async {
    homeworkSamples.add(courseID);
    return [];
  }

  @override
  Future<List<CalendarEvent>> getCalendar(
    String startDate,
    String endDate, {
    bool graduate = false,
  }) async {
    calendarWindows.add((startDate, endDate));
    if (calendarWindows.length == 1) throw firstCalendarFailure;
    return [];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SampleFile implements CourseFile {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

CalendarEvent _event({
  required String status,
  String start = '',
  String end = '',
  String room = '',
}) => CalendarEvent(
  location: room,
  status: status,
  startTime: start,
  endTime: end,
  date: '2027-01-05',
  courseName: 'exam in a private course',
);
