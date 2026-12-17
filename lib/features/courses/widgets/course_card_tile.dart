import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/design/app_materials.dart';
import '../../../core/design/app_theme_colors.dart';
import '../../../core/design/course_glass.dart';
import '../../../core/design/typography.dart';
import '../providers/course_workbench_models.dart';

class CourseCardTile extends StatelessWidget {
  const CourseCardTile({
    super.key,
    required this.card,
    required this.isEditing,
    required this.onTap,
    this.onLongPress,
    this.onMenu,
  });

  final ResolvedCourseCardModel card;
  final bool isEditing;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final ValueChanged<Rect>? onMenu;

  static const _inset = 16.0;
  static const _verticalInset = 14.0;
  static const _identityEndInset = 4.0;
  static const _controlExtent = 48.0;
  static const _glyphExtent = 40.0;
  static const _identityGap = 2.0;
  static const _dividerGap = 4.0;
  static const _statsTop = 8.0;
  static const _statGap = 10.0;
  static const _statRunGap = 4.0;
  static const _titleLines = 2;

  static TextStyle get _titleStyle => AppTypography.titleLarge.copyWith(
    inherit: false,
    fontWeight: FontWeight.w500,
  );

  static TextStyle get _teacherStyle =>
      AppTypography.bodySmall.copyWith(inherit: false);

  static TextStyle _statStyle(bool active) => AppTypography.bodySmall.copyWith(
    inherit: false,
    fontWeight: active ? FontWeight.w500 : FontWeight.w400,
    fontFeatures: const [FontFeature.tabularFigures()],
  );

  static Iterable<({String label, bool active})> _stats(
    ResolvedCourseCardModel card,
  ) sync* {
    if (card.pendingHomeworks > 0) {
      yield (label: '${card.pendingHomeworks} 待交', active: true);
    }
    if (card.unreadNotifications > 0) {
      yield (label: '${card.unreadNotifications} 未读', active: true);
    }
    yield (label: '${card.totalFiles} 文件', active: false);
  }

  /// Each grid row fits its own content. The control area uses the same height
  /// in both modes, and the statistics always receive the full text width.
  static double gridExtent(
    BuildContext context, {
    required ResolvedCourseCardModel card,
    required double width,
  }) {
    final contentWidth = math.max(1.0, width - _inset * 2);
    final painter = TextPainter(
      textScaler: MediaQuery.textScalerOf(context),
      textDirection: Directionality.of(context),
      locale: Localizations.maybeLocaleOf(context),
    );
    Size measure(String label, TextStyle style, {int? maxLines}) {
      painter
        ..text = TextSpan(text: label, style: style)
        ..maxLines = maxLines
        ..ellipsis = maxLines == null ? null : '…'
        ..layout(maxWidth: contentWidth);
      return painter.size;
    }

    final title = measure(
      card.displayTitle,
      _titleStyle,
      maxLines: _titleLines,
    );
    final identityHeight = math.max(
      _controlExtent,
      measure(card.secondaryLabel, _teacherStyle, maxLines: 1).height,
    );
    var runWidth = 0.0;
    var runHeight = 0.0;
    var statHeight = 0.0;
    for (final stat in _stats(card)) {
      final size = measure(stat.label, _statStyle(stat.active));
      if (runWidth > 0 && runWidth + _statGap + size.width > contentWidth) {
        statHeight += runHeight + _statRunGap;
        runWidth = 0;
        runHeight = 0;
      }
      runWidth += (runWidth == 0 ? 0 : _statGap) + size.width;
      runHeight = math.max(runHeight, size.height);
    }
    painter.dispose();
    return (_verticalInset * 2 +
            title.height +
            _identityGap +
            identityHeight +
            _dividerGap +
            1 +
            _statsTop +
            statHeight +
            runHeight)
        .ceilToDouble();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final tone = StudyPalette.course(
      context,
      card.course.id,
      accentKey: card.accentKey,
    );
    final palette = StudyPalette.of(context, tone);
    final teacher = card.secondaryLabel;
    final seal = CourseSeal.fromIdentity(card.identity, size: _glyphExtent);

    return CourseGlassSurface(
      tone: tone,
      onTap: onTap,
      onLongPress: onLongPress,
      mouseCursor: onTap == null
          ? null
          : isEditing
          ? SystemMouseCursors.grab
          : SystemMouseCursors.click,
      onSecondaryTapDown: onMenu == null
          ? null
          : (details) => onMenu!(details.globalPosition & Size.zero),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: _verticalInset),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: _inset),
              child: Tooltip(
                triggerMode: TooltipTriggerMode.manual,
                message: card.hasCustomAlias
                    ? '${card.displayTitle}\n${card.course.name}'
                    : card.course.name,
                child: Text(
                  card.displayTitle,
                  style: _titleStyle.copyWith(color: c.text),
                  maxLines: _titleLines,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            const SizedBox(height: _identityGap),
            Padding(
              padding: const EdgeInsetsDirectional.only(
                start: _inset,
                end: _identityEndInset,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Tooltip(
                      triggerMode: TooltipTriggerMode.manual,
                      message: teacher,
                      child: Text(
                        teacher,
                        style: _teacherStyle.copyWith(color: c.subtitle),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  if (isEditing)
                    Builder(
                      builder: (context) => IconButton(
                        tooltip: '课程选项',
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(
                          width: _controlExtent,
                          height: _controlExtent,
                        ),
                        onPressed: onMenu == null
                            ? null
                            : () {
                                final box =
                                    context.findRenderObject()! as RenderBox;
                                onMenu!(
                                  box.localToGlobal(Offset.zero) & box.size,
                                );
                              },
                        icon: Ink(
                          width: 34,
                          height: 34,
                          decoration: ShapeDecoration(
                            color: palette.accent.withAlpha(
                              context.isDark ? 36 : 26,
                            ),
                            shape: const CircleBorder(),
                          ),
                          child: Icon(
                            Icons.more_horiz_rounded,
                            size: 22,
                            color: Color.lerp(palette.accent, c.text, .32),
                          ),
                        ),
                      ),
                    )
                  else
                    SizedBox.square(
                      dimension: _controlExtent,
                      child: Center(child: seal),
                    ),
                ],
              ),
            ),
            const Spacer(),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: _inset),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: _dividerGap),
                  Divider(
                    height: 1,
                    thickness: 1,
                    color: palette.edge.withAlpha(110),
                  ),
                  const SizedBox(height: _statsTop),
                  Wrap(
                    spacing: _statGap,
                    runSpacing: _statRunGap,
                    children: [
                      for (final stat in _stats(card))
                        Text(
                          stat.label,
                          style: _statStyle(stat.active).copyWith(
                            color: stat.active
                                ? Color.lerp(palette.accent, c.text, .32)
                                : c.subtitle,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
