import 'package:flutter/material.dart';

import '../../../core/design/app_materials.dart';
import '../../../core/design/app_theme_colors.dart';
import '../../../core/design/file_type_icon.dart';
import '../../../core/design/typography.dart';
import '../providers/search_models.dart';

class SearchSectionHeader extends StatelessWidget {
  const SearchSectionHeader({
    super.key,
    required this.section,
    required this.count,
    required this.collapsed,
    required this.onTap,
  });

  final SearchSectionMeta section;
  final int count;
  final bool collapsed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(12, 12, 0, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            section.title,
                            style: AppTypography.titleSmall.copyWith(
                              color: c.text,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '$count',
                          style: AppTypography.labelMedium.copyWith(
                            color: c.subtitle,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    collapsed
                        ? Icons.expand_more_rounded
                        : Icons.expand_less_rounded,
                    size: 18,
                    color: c.subtitle,
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: c.border),
          ],
        ),
      ),
    );
  }
}

class SearchResultTile extends StatelessWidget {
  const SearchResultTile({
    super.key,
    required this.result,
    required this.onTap,
  });
  final SearchResult result;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final course = StudyPalette.of(
      context,
      StudyPalette.course(context, result.courseId),
    );
    final isCourse = result.kind == SearchResultKind.course;
    final extension = result.fileExtension;
    final identity = CourseIdentityScope.find(context, result.courseId);
    final titleStyle = AppTypography.titleMedium.copyWith(
      color: c.text,
      fontSize: 15,
      height: 1.45,
    );
    return Material(
      color: c.surface.withValues(alpha: 0.7),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              if (isCourse) ...[
                CourseSeal(courseId: result.courseId, size: 36),
                const SizedBox(width: 14),
              ],
              if (extension != null) ...[
                SizedBox(
                  width: 36,
                  child: FileTypeIcon(extension: extension, size: 28),
                ),
                const SizedBox(width: 14),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (extension != null && extension.isNotEmpty)
                      _SearchFileTitle(
                        title: result.title,
                        extension: extension,
                        style: titleStyle,
                      )
                    else
                      Text(
                        isCourse
                            ? identity?.displayTitle ?? result.title
                            : result.title,
                        style: titleStyle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    const SizedBox(height: 6),
                    Text(
                      isCourse && identity?.hasCustomAlias == true
                          ? [
                              identity!.courseName,
                              result.subtitle,
                            ].where((value) => value.isNotEmpty).join(' · ')
                          : result.subtitle,
                      style: AppTypography.bodySmall.copyWith(
                        color: isCourse ? c.subtitle : course.accent,
                        height: 1.5,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (result.isFavorite || result.isDownloaded) ...[
                      const SizedBox(height: 7),
                      Wrap(
                        spacing: 10,
                        runSpacing: 4,
                        children: [
                          if (result.isFavorite)
                            Text(
                              '已收藏',
                              style: AppTypography.labelSmall.copyWith(
                                color: StudyPalette.of(
                                  context,
                                  StudyTone.ochre,
                                ).accent,
                              ),
                            ),
                          if (result.isDownloaded)
                            Text(
                              '已下载',
                              style: AppTypography.labelSmall.copyWith(
                                color: StudyPalette.of(
                                  context,
                                  StudyTone.jade,
                                ).accent,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SearchFileTitle extends StatelessWidget {
  const _SearchFileTitle({
    required this.title,
    required this.extension,
    required this.style,
  });

  final String title;
  final String extension;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    const maxLines = 2;
    final suffixStart = title.length - extension.length - 1;
    if (suffixStart <= 0 ||
        title.substring(suffixStart).toLowerCase() != '.$extension') {
      return Text(
        title,
        style: style,
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(
            text: title,
            style: DefaultTextStyle.of(context).style.merge(style),
          ),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          locale: Localizations.maybeLocaleOf(context),
          maxLines: maxLines,
        )..layout(maxWidth: constraints.maxWidth);
        final needsEllipsis = painter.didExceedMaxLines;
        painter.dispose();
        if (!needsEllipsis) {
          return Text(
            title,
            style: style,
            maxLines: maxLines,
            overflow: TextOverflow.ellipsis,
          );
        }
        return Semantics(
          label: title,
          excludeSemantics: true,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Flexible(
                child: Text(
                  title.substring(0, suffixStart),
                  style: style,
                  maxLines: maxLines,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: constraints.maxWidth / 2),
                child: Text(
                  title.substring(suffixStart),
                  style: style,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
