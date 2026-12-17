import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learn_y/core/database/database.dart' as db;
import 'package:learn_y/core/providers/providers.dart';
import 'package:learn_y/features/assignments/homework_detail_screen.dart';
import 'package:learn_y/features/assignments/providers/assignments_providers.dart';
import 'package:learn_y/features/assignments/widgets/assignment_list_item.dart';

void main() {
  testWidgets('numeric grade keeps an explicit score unit on a phone row', (
    tester,
  ) async {
    await tester.pumpWidget(
      _testApp(
        AssignmentListItem(
          homework: _homework(grade: 99.5),
          courseName: '算法设计',
          now: DateTime(2026, 3, 18, 10),
          onTap: () {},
        ),
      ),
    );

    expect(find.text('99.5 分'), findsOneWidget);
    expect(find.text('已批改'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('symbolic grade is shown directly without a redundant state', (
    tester,
  ) async {
    await tester.pumpWidget(
      _testApp(
        AssignmentListItem(
          homework: _homework(grade: -100, gradeContent: '<p>已阅</p>'),
          courseName: '',
          now: DateTime(2026, 3, 18, 10),
          onTap: () {},
        ),
      ),
    );

    expect(find.text('已阅'), findsOneWidget);
    expect(find.text('已批改'), findsNothing);
  });

  testWidgets('feedback becomes the result when there is no score or grade', (
    tester,
  ) async {
    final homework = _homework(gradeContent: '<p><strong>已阅</strong></p>');

    await tester.pumpWidget(_testApp(_listItem(homework), width: 260));

    expect(find.text('已阅'), findsOneWidget);
    expect(find.text('已批改'), findsNothing);
    expect(_paragraphFor(tester, '已阅').didExceedMaxLines, isFalse);
  });

  testWidgets('the allocated card width determines where feedback truncates', (
    tester,
  ) async {
    const comment = '推导清楚，留意边界条件。';
    final homework = _homework(gradeContent: '<p>$comment</p>');

    await tester.pumpWidget(_testApp(_listItem(homework), width: 260));
    expect(_paragraphFor(tester, comment).didExceedMaxLines, isTrue);

    await tester.pumpWidget(_testApp(_listItem(homework), width: 580));
    expect(_paragraphFor(tester, comment).didExceedMaxLines, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a numeric result and a preview link through to full feedback', (
    tester,
  ) async {
    const firstParagraph = '推导清楚，留意边界条件。';
    const lastParagraph = '请再说明最坏情况下的时间复杂度，并补充一个示例。';
    final homework = _homework(
      grade: 99.5,
      gradeContent:
          '<p><strong>$firstParagraph</strong></p><p>$lastParagraph</p>'
          '<script>hidden</script>',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          homeworkDetailProvider(
            homework.id,
          ).overrideWith((ref) => Stream.value(homework)),
          minuteTickProvider.overrideWith(
            (ref) => Stream.value(DateTime(2026, 3, 18, 10)),
          ),
        ],
        child: _testApp(
          Builder(
            builder: (context) => _listItem(
              homework,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => HomeworkDetailScreen(
                    homeworkId: homework.id,
                    courseId: homework.courseId,
                    courseName: '算法设计',
                  ),
                ),
              ),
            ),
          ),
          width: 260,
        ),
      ),
    );

    expect(find.text('99.5 分'), findsOneWidget);
    expect(
      _paragraphFor(tester, '$firstParagraph $lastParagraph').didExceedMaxLines,
      isTrue,
    );

    await tester.tap(find.text('第一章习题'));
    await tester.pumpAndSettle();

    expect(find.text('批改评语'), findsOneWidget);
    expect(find.text(firstParagraph, findRichText: true), findsOneWidget);
    expect(find.text(lastParagraph, findRichText: true), findsOneWidget);
    expect(find.text('hidden', findRichText: true), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty grade feedback falls back to the graded state', (
    tester,
  ) async {
    final homework = _homework(gradeContent: '<p>&nbsp;<br></p>');

    await tester.pumpWidget(_testApp(_listItem(homework)));

    expect(find.text('已批改'), findsOneWidget);
  });
}

RenderParagraph _paragraphFor(WidgetTester tester, String text) =>
    tester.renderObject<RenderParagraph>(
      find.descendant(of: find.text(text), matching: find.byType(RichText)),
    );

Widget _listItem(db.Homework homework, {VoidCallback? onTap}) =>
    AssignmentListItem(
      homework: homework,
      courseName: '算法设计',
      now: DateTime(2026, 3, 18, 10),
      onTap: onTap ?? () {},
    );

Widget _testApp(Widget child, {double width = 328}) => MaterialApp(
  home: Scaffold(
    body: Align(
      alignment: Alignment.topLeft,
      child: SizedBox(width: width, child: child),
    ),
  ),
);

db.Homework _homework({double? grade, String? gradeContent}) => db.Homework(
  id: 'homework',
  courseId: 'course',
  baseId: 'homework',
  title: '第一章习题',
  description: null,
  deadline: DateTime(2026, 3, 20, 18).millisecondsSinceEpoch.toString(),
  lateSubmissionDeadline: null,
  submitTime: null,
  submitted: true,
  graded: true,
  grade: grade,
  gradeLevel: null,
  graderName: null,
  gradeContent: gradeContent,
  gradeTime: null,
  isLateSubmission: false,
  completionType: null,
  submissionType: null,
  isFavorite: false,
  comment: null,
  attachmentJson: null,
  answerContent: null,
  answerAttachmentJson: null,
  submittedContent: null,
  submittedAttachmentJson: null,
  gradeAttachmentJson: null,
);
