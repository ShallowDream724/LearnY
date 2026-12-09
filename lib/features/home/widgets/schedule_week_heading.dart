import 'package:flutter/material.dart';

import '../../../core/design/app_theme_colors.dart';

/// Shared week/date presentation. The calendar owns numbering, not this view.
class ScheduleWeekHeading extends StatelessWidget {
  const ScheduleWeekHeading({
    super.key,
    required this.weekNumber,
    required this.dateLabel,
    required this.style,
    this.isExamWeek = false,
    this.textAlign = TextAlign.start,
  });

  final int? weekNumber;
  final String dateLabel;
  final TextStyle style;
  final bool isExamWeek;
  final TextAlign textAlign;

  String get _weekLabel => weekNumber == null
      ? '周次待确认'
      : '第 $weekNumber 周${isExamWeek ? ' · 考试周' : ''}';
  String get label => '$_weekLabel · $dateLabel';

  @override
  Widget build(BuildContext context) => Text.rich(
    TextSpan(
      style: style,
      children: [
        TextSpan(
          text: _weekLabel,
          style: TextStyle(
            color: weekNumber == null
                ? context.colors.subtitle
                : context.colors.infoAccent,
          ),
        ),
        TextSpan(text: ' · $dateLabel'),
      ],
    ),
    textAlign: textAlign,
    softWrap: true,
  );
}
