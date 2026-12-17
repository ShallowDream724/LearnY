import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_theme_colors.dart';
import 'typography.dart';

/// An unchecked choice reserves the same trailing space as a checked one.
/// Ordinary commands omit [checked] entirely.
class StudyMenuItem<T> {
  const StudyMenuItem({
    required this.value,
    required this.label,
    this.icon,
    this.iconColor,
    this.description,
    this.checked,
    this.count,
    this.enabled = true,
    this.dividerBefore = false,
  });

  final T value;
  final String label;
  final IconData? icon;
  final Color? iconColor;
  final String? description;
  final bool? checked;
  final int? count;
  final bool enabled;
  final bool dividerBefore;
}

/// Use [builder] to retain a page-specific trigger and its focus behavior.
class StudyMenuButton<T> extends StatefulWidget {
  const StudyMenuButton({
    super.key,
    required this.tooltip,
    required this.items,
    required this.onSelected,
    this.enabled = true,
    this.icon,
    this.child,
    this.builder,
  }) : assert(icon == null || child == null);

  final String tooltip;
  final List<StudyMenuItem<T>> items;
  final ValueChanged<T> onSelected;
  final bool enabled;
  final Widget? icon;
  final Widget? child;
  final Widget Function(FocusNode, VoidCallback?)? builder;

  @override
  State<StudyMenuButton<T>> createState() => _StudyMenuButtonState<T>();
}

class _StudyMenuButtonState<T> extends State<StudyMenuButton<T>> {
  final _focusNode = FocusNode(debugLabel: 'Study menu trigger');
  bool _pointer = false;

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    final box = context.findRenderObject()! as RenderBox;
    final selected = await _pickMenuItem<T>(
      context: context,
      anchor: box.localToGlobal(Offset.zero) & box.size,
      items: widget.items,
    );
    if (!mounted) return;
    if (_pointer) _focusNode.unfocus();
    if (selected != null) widget.onSelected(selected.value);
  }

  @override
  Widget build(BuildContext context) {
    final open = widget.enabled && widget.items.isNotEmpty ? _open : null;
    return Focus(
      canRequestFocus: false,
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent) _pointer = false;
        return KeyEventResult.ignored;
      },
      child: Listener(
        onPointerDown: (_) => _pointer = true,
        child: Tooltip(
          message: widget.tooltip,
          child:
              widget.builder?.call(_focusNode, open) ??
              (widget.child == null
                  ? IconButton(
                      focusNode: _focusNode,
                      onPressed: open,
                      icon: widget.icon ?? const Icon(Icons.more_horiz_rounded),
                    )
                  : InkWell(
                      focusNode: _focusNode,
                      onTap: open,
                      borderRadius: BorderRadius.circular(12),
                      child: widget.child,
                    )),
        ),
      ),
    );
  }
}

/// [anchor] is in global coordinates. A zero-size rect is a pointer location.
Future<T?> showStudyMenu<T>({
  required BuildContext context,
  required List<StudyMenuItem<T>> items,
  Rect? anchor,
  String? title,
  String? subtitle,
}) async => (await _pickMenuItem(
  context: context,
  items: items,
  anchor: anchor,
  title: title,
  subtitle: subtitle,
))?.value;

// Keep cancellation distinct from picking a nullable option such as "all".
Future<StudyMenuItem<T>?> _pickMenuItem<T>({
  required BuildContext context,
  required List<StudyMenuItem<T>> items,
  Rect? anchor,
  String? title,
  String? subtitle,
}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  final overlay = navigator.overlay!.context.findRenderObject()! as RenderBox;
  final origin = anchor == null
      ? overlay.size.center(Offset.zero) & Size.zero
      : overlay.globalToLocal(anchor.topLeft) & anchor.size;
  return navigator.push(
    _StudyMenuRoute<StudyMenuItem<T>>(
      anchor: origin,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      reducedMotion: MediaQuery.disableAnimationsOf(context),
      child: InheritedTheme.captureAll(
        context,
        _MenuPanel<T>(title: title, subtitle: subtitle, items: items),
        to: navigator.context,
      ),
    ),
  );
}

class _StudyMenuRoute<T> extends PopupRoute<T> {
  _StudyMenuRoute({
    required this.anchor,
    required this.barrierLabel,
    required this.reducedMotion,
    required this.child,
  }) : super(
         traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
         directionalTraversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
       );

  final Rect anchor;
  final Widget child;
  final bool reducedMotion;
  @override
  final String barrierLabel;
  @override
  Color? get barrierColor => null;
  @override
  bool get barrierDismissible => true;
  @override
  Duration get transitionDuration =>
      reducedMotion ? Duration.zero : const Duration(milliseconds: 155);
  @override
  Duration get reverseTransitionDuration =>
      reducedMotion ? Duration.zero : const Duration(milliseconds: 100);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final bounds = MediaQuery.sizeOf(context);
    final insets =
        MediaQuery.paddingOf(context) +
        MediaQuery.viewInsetsOf(context) +
        const EdgeInsets.all(10);
    final right = anchor.center.dx > bounds.width / 2;
    final above =
        anchor.center.dy > (bounds.height + insets.top - insets.bottom) / 2;
    final progress = animation.drive(CurveTween(curve: Curves.easeOutCubic));
    return CustomSingleChildLayout(
      delegate: _MenuPosition(anchor, insets, above, right),
      child: FadeTransition(
        opacity: progress,
        child: ScaleTransition(
          alignment: Alignment(right ? 1 : -1, above ? 1 : -1),
          scale: Tween(begin: .965, end: 1.0).animate(progress),
          child: child,
        ),
      ),
    );
  }
}

class _MenuPosition extends SingleChildLayoutDelegate {
  _MenuPosition(this.anchor, this.insets, this.above, this.right);

  final Rect anchor;
  final EdgeInsets insets;
  final bool above;
  final bool right;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.loosen().deflate(insets);

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final x = right ? anchor.right - childSize.width : anchor.left;
    final y = above ? anchor.top - childSize.height - 5 : anchor.bottom + 5;
    final room = insets.deflateSize(size);
    return Offset(
      insets.left +
          (x - insets.left).clamp(
            0.0,
            math.max(0, room.width - childSize.width),
          ),
      insets.top +
          (y - insets.top).clamp(
            0.0,
            math.max(0, room.height - childSize.height),
          ),
    );
  }

  @override
  bool shouldRelayout(_MenuPosition old) =>
      old.anchor != anchor ||
      old.insets != insets ||
      old.above != above ||
      old.right != right;
}

class _MenuPanel<T> extends StatelessWidget {
  const _MenuPanel({required this.items, this.title, this.subtitle});
  final List<StudyMenuItem<T>> items;
  final String? title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final selected = items.indexWhere(
      (item) => item.checked == true && item.enabled,
    );
    final first = selected < 0
        ? items.indexWhere((item) => item.enabled)
        : selected;
    final divider = Divider(
      height: 9,
      indent: 11,
      endIndent: 11,
      thickness: .7,
      color: c.border,
    );
    return Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label: MaterialLocalizations.of(context).popupMenuLabel,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(19),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withAlpha(c.isDark ? 68 : 22),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
            BoxShadow(
              color: Colors.black.withAlpha(c.isDark ? 56 : 14),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Material(
          color: c.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(19),
            side: BorderSide(color: c.border, width: .7),
          ),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: title == null ? 176 : 264,
              maxWidth: (MediaQuery.textScalerOf(context).scale(15) * 21).clamp(
                320,
                420,
              ),
            ),
            child: IntrinsicWidth(
              child: SingleChildScrollView(
                primary: false,
                padding: const EdgeInsets.all(6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (title != null) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title!,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: AppTypography.titleMedium.copyWith(
                                color: c.text,
                              ),
                            ),
                            if (subtitle?.isNotEmpty == true) ...[
                              const SizedBox(height: 2),
                              Text(
                                subtitle!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTypography.bodySmall.copyWith(
                                  color: c.subtitle,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      divider,
                    ],
                    for (final (i, item) in items.indexed) ...[
                      if (item.dividerBefore) divider,
                      _MenuRow<T>(item: item, autofocus: i == first),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MenuRow<T> extends StatelessWidget {
  const _MenuRow({required this.item, required this.autofocus});
  final StudyMenuItem<T> item;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final selected = item.checked == true;
    final foreground = selected ? c.infoAccent : c.text;
    return MergeSemantics(
      child: Semantics(
        selected: item.checked,
        child: TextButton(
          autofocus: autofocus,
          // Autofocus alone doesn't reveal an offscreen selection. Limit the
          // adjustment to this menu's own scroll position.
          onFocusChange: autofocus && selected
              ? (focused) {
                  if (!focused || !context.mounted) return;
                  final position = Scrollable.of(context).position;
                  if (!position.hasContentDimensions ||
                      position.maxScrollExtent <= 0) {
                    return;
                  }
                  position.ensureVisible(
                    context.findRenderObject()!,
                    alignment: .5,
                  );
                }
              : null,
          onPressed: item.enabled ? () => Navigator.pop(context, item) : null,
          style:
              TextButton.styleFrom(
                foregroundColor: foreground,
                disabledForegroundColor: c.subtitle.withAlpha(160),
                backgroundColor: selected
                    ? c.infoAccent.withAlpha(28)
                    : Colors.transparent,
                minimumSize: const Size(0, 44),
                visualDensity: VisualDensity.standard,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(13),
                ),
                textStyle: AppTypography.titleMedium,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                splashFactory: NoSplash.splashFactory,
              ).copyWith(
                overlayColor: WidgetStateProperty.resolveWith((states) {
                  if (states.contains(WidgetState.pressed)) {
                    return c.infoAccent.withAlpha(42);
                  }
                  if (states.contains(WidgetState.focused)) {
                    return c.infoAccent.withAlpha(30);
                  }
                  if (states.contains(WidgetState.hovered)) {
                    return c.text.withAlpha(15);
                  }
                  return null;
                }),
              ),
          child: Row(
            children: [
              if (item.icon != null) ...[
                Icon(
                  item.icon,
                  size: 20,
                  color: item.enabled ? item.iconColor ?? c.infoAccent : null,
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.label),
                    if (item.description != null) ...[
                      const SizedBox(height: 3),
                      Text(
                        item.description!,
                        style: AppTypography.bodySmall.copyWith(
                          color: c.subtitle,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (item.count != null) ...[
                const SizedBox(width: 16),
                Text(
                  '${item.count}',
                  style: AppTypography.bodyMedium.copyWith(
                    color: selected ? c.infoAccent : c.subtitle,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
              if (item.checked != null)
                SizedBox(
                  width: 30,
                  child: selected
                      ? Align(
                          alignment: Alignment.centerRight,
                          child: Icon(
                            Icons.check_rounded,
                            size: 19,
                            color: c.infoAccent,
                          ),
                        )
                      : null,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
