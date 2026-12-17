import 'package:flutter/material.dart';

import 'study_menu_anchor.dart';

enum HomeworkReminderMenuAction { markNoSubmissionNeeded, restoreReminder }

Future<HomeworkReminderMenuAction?> showHomeworkReminderMenu(
  BuildContext context, {
  required String title,
  required String courseName,
  required bool isNoSubmissionNeeded,
  required Rect anchor,
}) => showStudyMenu<HomeworkReminderMenuAction>(
  context: context,
  anchor: anchor,
  title: title,
  subtitle: courseName,
  items: [
    if (isNoSubmissionNeeded)
      const StudyMenuItem(
        value: HomeworkReminderMenuAction.restoreReminder,
        icon: Icons.notifications_active_outlined,
        label: '恢复提醒',
        description: '重新显示在待交作业中',
      )
    else
      const StudyMenuItem(
        value: HomeworkReminderMenuAction.markNoSubmissionNeeded,
        icon: Icons.notifications_off_outlined,
        label: '标记为无需提交',
        description: '仅调整本地提醒，不影响网络学堂',
      ),
  ],
);
