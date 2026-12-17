import 'package:flutter_test/flutter_test.dart';
import 'package:learn_y/core/utils/homework_grade_display.dart';

void main() {
  group('homework grade comments', () {
    test('flattens visible rich text without shortening it', () {
      const html =
          '<!-- note --><p><strong>已阅</strong>&nbsp;很好</p>'
          '<p>检查 &lt;边界&gt;<br>再补充推导过程</p>'
          '<script>hidden</script>';

      expect(homeworkGradeCommentPreview(html), '已阅 很好 检查 <边界> 再补充推导过程');
      expect(hasHomeworkGradeComment(html), isTrue);
    });

    test('ignores empty feedback, including editor placeholders', () {
      for (final html in [
        null,
        '',
        '<p>&nbsp;<br>&#8203;</p><!-- empty -->',
        '<ul><li>→</li></ul>',
        '<span>undefined</span>',
        '<img src=" ">',
      ]) {
        expect(homeworkGradeCommentPreview(html), isNull, reason: '$html');
        expect(hasHomeworkGradeComment(html), isFalse, reason: '$html');
      }
    });

    test('keeps image-only feedback available in the details', () {
      const html = '<p><img src="feedback.png"></p>';

      expect(homeworkGradeCommentPreview(html), isNull);
      expect(hasHomeworkGradeComment(html), isTrue);
    });
  });

  group('resolveHomeworkGradeDisplay', () {
    test('prefers symbolic label for sentinel negative grades', () {
      final display = resolveHomeworkGradeDisplay(
        grade: -100,
        gradeLevel: null,
      );

      expect(display.numericGrade, isNull);
      expect(display.gradeLevelKey, 'checked');
      expect(display.gradeLevelLabel, '已阅');
      expect(display.primaryLabel, '已阅');
      expect(display.compactBadgeLabel, '已阅');
    });

    test('keeps numeric grades for normal scored homework', () {
      final display = resolveHomeworkGradeDisplay(grade: 95, gradeLevel: null);

      expect(display.numericGrade, 95);
      expect(display.gradeLevelLabel, isNull);
      expect(display.primaryLabel, '95');
    });

    test('compresses long symbolic labels for badge display', () {
      final display = resolveHomeworkGradeDisplay(
        grade: null,
        gradeLevel: 'exempted course',
      );

      expect(display.gradeLevelLabel, '免课');
      expect(display.compactBadgeLabel, '免课');
    });
  });
}
