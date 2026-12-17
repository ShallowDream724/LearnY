import 'package:flutter/material.dart';

import '../../../core/database/database.dart';
import '../../../core/design/app_materials.dart';
import '../../../core/design/app_theme_colors.dart';
import '../../../core/design/typography.dart';
import '../../../core/utils/deadline_time.dart';
import '../../../core/utils/homework_grade_display.dart';

class AssignmentListItem extends StatelessWidget {
  const AssignmentListItem({
    super.key,
    required this.homework,
    required this.courseName,
    required this.now,
    required this.onTap,
    this.noSubmissionNeeded = false,
    this.onReminder,
  });

  final Homework homework;
  final String courseName;
  final DateTime now;
  final bool noSubmissionNeeded;
  final VoidCallback onTap;
  final ValueChanged<Rect>? onReminder;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final course = StudyPalette.of(
      context,
      StudyPalette.course(context, homework.courseId),
    );
    final deadline = tryParseEpochMillisToLocal(homework.deadline);
    final overdue =
        !homework.submitted &&
        !homework.graded &&
        !noSubmissionNeeded &&
        deadline != null &&
        deadline.isBefore(now);
    final grade = resolveHomeworkGradeDisplay(
      grade: homework.grade,
      gradeLevel: homework.gradeLevel,
    );
    final hasGrade = homework.graded && grade.hasDisplayValue;
    final numericGrade = hasGrade && grade.isNumeric;
    final gradeComment = homework.graded
        ? homeworkGradeCommentPreview(homework.gradeContent)
        : null;
    final commentIsOutcome = !hasGrade && gradeComment != null;
    final status = homework.graded
        ? '已批改'
        : homework.submitted
        ? '已提交'
        : noSubmissionNeeded
        ? '无需提交'
        : overdue
        ? '已超期'
        : '待提交';
    final stateTone = overdue
        ? StudyTone.rose
        : homework.submitted || homework.graded
        ? StudyTone.jade
        : noSubmissionNeeded
        ? StudyTone.slate
        : StudyTone.ochre;
    final state = StudyPalette.of(context, stateTone);
    final deadlineLabel = deadline == null
        ? '截止时间待定'
        : formatRelativeDeadlineLabel(deadline, now: now);
    final hasReminder =
        onReminder != null && !homework.graded && !homework.submitted;
    final outcomeLabel = hasGrade
        ? grade.primaryLabel!
        : gradeComment ?? status;
    final hasSeparateComment =
        hasGrade && gradeComment != null && gradeComment != outcomeLabel;

    Widget title() => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (courseName.isNotEmpty) ...[
          Row(
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: course.accent,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  courseName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.bodySmall.copyWith(color: course.accent),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
        ],
        Text(
          homework.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: AppTypography.titleMedium.copyWith(
            color: c.text,
            fontSize: 15,
            height: 1.45,
          ),
        ),
      ],
    );
    Widget deadlineText() => Text(
      deadlineLabel,
      style: AppTypography.bodySmall.copyWith(
        color: overdue ? state.accent : c.subtitle,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
    Widget outcome() {
      final primary = Text.rich(
        TextSpan(
          text: outcomeLabel,
          children: numericGrade
              ? [
                  TextSpan(
                    text: ' 分',
                    style: AppTypography.labelMedium.copyWith(
                      color: state.accent,
                    ),
                  ),
                ]
              : null,
        ),
        maxLines: 1,
        textAlign: TextAlign.right,
        overflow: TextOverflow.ellipsis,
        semanticsLabel: commentIsOutcome ? '批改评语：$outcomeLabel' : null,
        style: AppTypography.titleMedium.copyWith(
          color: state.accent,
          fontSize: numericGrade ? 30 : 15,
          height: 1.2,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      );
      if (numericGrade) return FittedBox(fit: BoxFit.scaleDown, child: primary);
      if (!hasReminder) return primary;
      return Builder(
        builder: (buttonContext) => Tooltip(
          message: '作业提醒设置',
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () {
              final box = buttonContext.findRenderObject()! as RenderBox;
              onReminder!(box.localToGlobal(Offset.zero) & box.size);
            },
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(child: primary),
                  const SizedBox(width: 3),
                  Icon(
                    Icons.keyboard_arrow_down_rounded,
                    size: 16,
                    color: state.accent,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return GestureDetector(
      onSecondaryTapDown: hasReminder
          ? (details) => onReminder!(details.globalPosition & Size.zero)
          : null,
      onLongPressStart: hasReminder
          ? (details) => onReminder!(details.globalPosition & Size.zero)
          : null,
      child: Material(
        color: c.surface.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                final scaledText = MediaQuery.textScalerOf(context).scale(14);
                final wide = width >= 660 && scaledText < 20;
                final stacked = width < 300 || scaledText >= 23;
                final outcomeWidth = wide
                    ? width * 0.25
                    : hasReminder
                    ? MediaQuery.textScalerOf(context).scale(15) * 4 + 21
                    : 78.0;
                final result = outcome();
                final Widget summary;
                if (stacked) {
                  summary = Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      title(),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(child: deadlineText()),
                          const SizedBox(width: 16),
                          Flexible(
                            child: Align(
                              alignment: Alignment.centerRight,
                              child: result,
                            ),
                          ),
                        ],
                      ),
                    ],
                  );
                } else {
                  summary = Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: wide
                            ? title()
                            : Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  title(),
                                  const SizedBox(height: 10),
                                  deadlineText(),
                                ],
                              ),
                      ),
                      if (wide) ...[
                        const SizedBox(width: 24),
                        SizedBox(width: 152, child: deadlineText()),
                      ],
                      const SizedBox(width: 18),
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          minWidth: outcomeWidth,
                          maxWidth: commentIsOutcome && !wide
                              ? width * 0.4
                              : outcomeWidth,
                        ),
                        child: Align(
                          alignment: Alignment.centerRight,
                          widthFactor: 1,
                          child: result,
                        ),
                      ),
                    ],
                  );
                }
                if (!hasSeparateComment) return summary;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    summary,
                    const SizedBox(height: 8),
                    Text(
                      gradeComment,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      semanticsLabel: '批改评语：$gradeComment',
                      style: AppTypography.bodySmall.copyWith(
                        color: c.subtitle,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
