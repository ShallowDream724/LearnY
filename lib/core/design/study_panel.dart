import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'app_surfaces.dart';
import 'app_theme_colors.dart';
import 'typography.dart';

Future<T?> showStudyPanel<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  double maxWidth = 520,
}) {
  final reduceMotion = MediaQuery.disableAnimationsOf(context);
  final barrier = Colors.black.withAlpha(context.isDark ? 110 : 63);
  if (MediaQuery.sizeOf(context).width >= 600) {
    return showDialog<T>(
      context: context,
      barrierColor: barrier,
      animationStyle: reduceMotion ? AnimationStyle.noAnimation : null,
      builder: (context) => Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: _StudyPanelMaterial(child: builder(context)),
        ),
      ),
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: false,
    backgroundColor: Colors.transparent,
    barrierColor: barrier,
    sheetAnimationStyle: reduceMotion
        ? AnimationStyle.noAnimation
        : const AnimationStyle(
            duration: AppMotion.transition,
            reverseDuration: Duration(milliseconds: 160),
          ),
    builder: (context) {
      final media = MediaQuery.of(context);
      return Padding(
        padding: EdgeInsets.fromLTRB(
          12,
          12,
          12,
          math.max(media.viewPadding.bottom, media.viewInsets.bottom) + 12,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: media.size.height * .86),
          child: _StudyPanelMaterial(child: builder(context)),
        ),
      );
    },
  );
}

class _StudyPanelMaterial extends StatelessWidget {
  const _StudyPanelMaterial({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Material(
      color: Color.lerp(c.surface, c.bg, .34),
      elevation: context.isDark ? 14 : 10,
      shadowColor: Colors.black.withAlpha(context.isDark ? 140 : 58),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(color: c.border, width: .5),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

class StudyPanelHeader extends StatelessWidget {
  const StudyPanelHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.titleStyle,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final TextStyle? titleStyle;

  static const _leadingSize = 34.0;
  static const _leadingGap = 10.0;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(18, 8, 8, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (leading != null) ...[
                SizedBox.square(dimension: _leadingSize, child: leading),
                const SizedBox(width: _leadingGap),
              ],
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style:
                        titleStyle ??
                        AppTypography.headlineSmall.copyWith(color: c.text),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: '关闭',
                onPressed: () => Navigator.of(context).pop(),
                constraints: const BoxConstraints.tightFor(
                  width: 48,
                  height: 48,
                ),
                icon: Icon(Icons.close_rounded, size: 20, color: c.subtitle),
              ),
            ],
          ),
          if (subtitle != null && subtitle!.isNotEmpty)
            Padding(
              padding: EdgeInsetsDirectional.only(
                start: leading == null ? 0 : _leadingSize + _leadingGap,
                end: 10,
              ),
              child: Text(
                subtitle!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.bodySmall.copyWith(color: c.subtitle),
              ),
            ),
        ],
      ),
    );
  }
}
