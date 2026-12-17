import 'package:flutter/material.dart';

import 'app_theme_colors.dart';
import 'study_panel.dart';
import 'typography.dart';

abstract final class AppActionSheet {
  static Future<bool?> show(
    BuildContext context, {
    required String title,
    String? subtitle,
    required String confirmLabel,
    Color? confirmColor,
    FontWeight confirmWeight = FontWeight.w600,
    String cancelLabel = '取消',
  }) {
    Widget confirm(BuildContext routeContext) => FilledButton(
      style: FilledButton.styleFrom(
        backgroundColor: confirmColor,
        minimumSize: const Size(86, 44),
        textStyle: TextStyle(fontWeight: confirmWeight),
      ),
      onPressed: () => Navigator.pop(routeContext, true),
      child: Text(confirmLabel),
    );
    Widget cancel(BuildContext routeContext) => TextButton(
      onPressed: () => Navigator.pop(routeContext, false),
      child: Text(cancelLabel),
    );
    return showStudyPanel<bool>(
      context,
      maxWidth: 420,
      builder: (routeContext) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(22, 20, 18, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(
                title,
                style: AppTypography.headlineSmall.copyWith(
                  color: routeContext.colors.text,
                ),
              ),
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 8),
              Text(
                subtitle,
                style: AppTypography.bodyMedium.copyWith(
                  color: routeContext.colors.subtitle,
                ),
              ),
            ],
            const SizedBox(height: 16),
            OverflowBar(
              spacing: 8,
              alignment: MainAxisAlignment.end,
              children: [cancel(routeContext), confirm(routeContext)],
            ),
          ],
        ),
      ),
    );
  }
}
