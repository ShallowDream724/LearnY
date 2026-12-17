import 'package:flutter/material.dart';

import '../../../core/design/app_materials.dart';
import '../../../core/design/app_theme_colors.dart';
import '../../../core/design/course_icons/course_icon_catalog.dart';
import '../../../core/design/responsive.dart';
import '../../../core/design/study_menu_anchor.dart';
import '../../../core/design/study_panel.dart';
import '../../../core/design/typography.dart';
import '../providers/course_color_assignment.dart';
import '../providers/course_workbench_models.dart';

export 'course_icon_picker.dart'
    show CourseIconPickerResult, showCourseIconPickerSheet;

enum CourseWorkbenchMenuAction {
  chooseIcon,
  chooseColor,
  editAlias,
  restoreDefault,
  moveEarlier,
  moveLater,
}

@immutable
class CourseAliasEditorResult {
  const CourseAliasEditorResult({required this.submitted, required this.alias});

  final bool submitted;
  final String? alias;
}

Future<CourseWorkbenchMenuAction?> showCourseWorkbenchMenu(
  BuildContext context, {
  required ResolvedCourseCardModel card,
  required Rect anchor,
  bool canMoveEarlier = false,
  bool canMoveLater = false,
}) {
  final accentKey = card.accentKey;
  final automatic = accentKey == null || accentKey.startsWith('auto:');
  final subtitle = card.displayTitle == card.course.name
      ? null
      : card.course.name;
  final items = <StudyMenuItem<CourseWorkbenchMenuAction>>[
    StudyMenuItem(
      value: CourseWorkbenchMenuAction.chooseIcon,
      icon: Icons.grid_view_rounded,
      label: '更换图标',
      description: resolveCourseIconOption(card.iconKey)?.label ?? '默认图标',
    ),
    StudyMenuItem(
      value: CourseWorkbenchMenuAction.chooseColor,
      icon: Icons.palette_outlined,
      label: '更换颜色',
      description: automatic ? '自动分配' : StudyTone.fromKey(accentKey)?.label,
    ),
    const StudyMenuItem(
      value: CourseWorkbenchMenuAction.editAlias,
      icon: Icons.short_text_rounded,
      label: '设置简称',
    ),
    if (canMoveEarlier)
      const StudyMenuItem(
        value: CourseWorkbenchMenuAction.moveEarlier,
        icon: Icons.arrow_upward_rounded,
        label: '向前移动',
        dividerBefore: true,
      ),
    if (canMoveLater)
      StudyMenuItem(
        value: CourseWorkbenchMenuAction.moveLater,
        icon: Icons.arrow_downward_rounded,
        label: '向后移动',
        dividerBefore: !canMoveEarlier,
      ),
    if (card.hasCustomIcon || card.hasCustomAlias || !automatic)
      const StudyMenuItem(
        value: CourseWorkbenchMenuAction.restoreDefault,
        icon: Icons.restart_alt_rounded,
        label: '恢复默认',
        description: '清除自定义图标、颜色和简称',
        dividerBefore: true,
      ),
  ];
  if (usesDesktopControls(context) || MediaQuery.sizeOf(context).width >= 600) {
    return showStudyMenu(
      context: context,
      title: card.displayTitle,
      subtitle: subtitle,
      anchor: anchor,
      items: items,
    );
  }
  return showStudyPanel(
    context,
    builder: (context) => _WorkbenchEditor(
      header: StudyPanelHeader(
        title: card.displayTitle,
        titleStyle: AppTypography.titleLarge.copyWith(
          fontWeight: FontWeight.w500,
          color: context.colors.text,
        ),
        subtitle: subtitle,
        leading: CourseSeal.fromIdentity(card.identity, size: 34),
      ),
      bodyPadding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      body: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Divider(
            height: 1,
            indent: 10,
            endIndent: 10,
            color: context.colors.border,
          ),
          const SizedBox(height: 4),
          for (final item in items) _CourseMenuRow(item: item),
        ],
      ),
    ),
  );
}

class _CourseMenuRow extends StatelessWidget {
  const _CourseMenuRow({required this.item});

  final StudyMenuItem<CourseWorkbenchMenuAction> item;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final opensEditor = switch (item.value) {
      CourseWorkbenchMenuAction.chooseIcon ||
      CourseWorkbenchMenuAction.chooseColor ||
      CourseWorkbenchMenuAction.editAlias => true,
      _ => false,
    };
    final description = item.description;
    final descriptionStyle = AppTypography.bodySmall.copyWith(
      color: c.subtitle,
    );
    return Column(
      children: [
        if (item.dividerBefore)
          Divider(height: 9, indent: 10, endIndent: 10, color: c.border),
        InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => Navigator.of(context).pop(item.value),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(10, 8, 8, 8),
              child: Row(
                children: [
                  Icon(item.icon, size: 20, color: c.subtitle),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.label,
                          style: AppTypography.titleMedium.copyWith(
                            color: c.text,
                          ),
                        ),
                        if (!opensEditor && description != null)
                          Text(description, style: descriptionStyle),
                      ],
                    ),
                  ),
                  if (opensEditor) ...[
                    if (description != null)
                      Expanded(
                        child: Text(
                          description,
                          textAlign: TextAlign.end,
                          style: descriptionStyle,
                        ),
                      ),
                    const SizedBox(width: 6),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: c.tertiary,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

Future<String?> showCourseColorPickerSheet(
  BuildContext context, {
  required ResolvedCourseCardModel card,
  required List<ResolvedCourseCardModel> cards,
}) => showStudyPanel<String>(
  context,
  builder: (_) => _CourseColorPicker(card: card, cards: cards),
);

class _CourseColorPicker extends StatefulWidget {
  const _CourseColorPicker({required this.card, required this.cards});

  final ResolvedCourseCardModel card;
  final List<ResolvedCourseCardModel> cards;

  @override
  State<_CourseColorPicker> createState() => _CourseColorPickerState();
}

class _CourseColorPickerState extends State<_CourseColorPicker> {
  late final String automaticKey = assignCourseColors(
    courseIds: {
      widget.card.course.id,
      ...widget.cards.map((card) => card.course.id),
    },
    savedKeys: {
      for (final card in widget.cards)
        if (card.course.id != widget.card.course.id)
          card.course.id: card.accentKey,
    },
  )[widget.card.course.id]!;
  late String selectedKey = StudyTone.fromKey(widget.card.accentKey) == null
      ? automaticKey
      : widget.card.accentKey!;
  late final usage = _courseColorUsage(widget.card, widget.cards);

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final automatic = selectedKey.startsWith('auto:');
    final automaticTone = StudyTone.fromKey(
      automatic ? selectedKey : automaticKey,
    )!;
    return _WorkbenchEditor(
      header: StudyPanelHeader(
        title: '更换颜色',
        subtitle: widget.card.displayTitle,
        leading: CourseSeal.fromIdentity(
          widget.card.copyWith(accentKey: selectedKey).identity,
          size: 34,
        ),
      ),
      footer: _EditorActions(
        onConfirm: () => Navigator.of(context).pop(selectedKey),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CourseColorChoice(
            label: '自动分配',
            detail: automaticTone.label,
            tone: automaticTone,
            selected: automatic,
            onTap: () => setState(() => selectedKey = automaticKey),
          ),
          const SizedBox(height: 10),
          Divider(height: 1, color: c.border),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, constraints) {
              final minWidth = MediaQuery.textScalerOf(context).scale(92);
              final columns = ((constraints.maxWidth + 8) / (minWidth + 8))
                  .floor()
                  .clamp(1, 4);
              final cellWidth =
                  (constraints.maxWidth - (columns - 1) * 8) / columns;
              return Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final tone in StudyTone.values)
                    SizedBox(
                      width: cellWidth,
                      child: _CourseColorChoice(
                        label: tone.label,
                        tone: tone,
                        usedBy: usage[tone] ?? const [],
                        selected:
                            !automatic &&
                            StudyTone.fromKey(selectedKey) == tone,
                        onTap: () => setState(() => selectedKey = tone.name),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

Map<StudyTone, List<String>> _courseColorUsage(
  ResolvedCourseCardModel current,
  List<ResolvedCourseCardModel> cards,
) {
  final usage = <StudyTone, List<String>>{};
  for (final card in cards) {
    final tone = StudyTone.fromKey(card.accentKey);
    if (tone != null && card.course.id != current.course.id) {
      (usage[tone] ??= []).add(card.displayTitle);
    }
  }
  return usage;
}

class _CourseColorChoice extends StatelessWidget {
  const _CourseColorChoice({
    required this.label,
    required this.tone,
    required this.selected,
    required this.onTap,
    this.detail,
    this.usedBy = const [],
  });

  final String label;
  final StudyTone tone;
  final bool selected;
  final VoidCallback onTap;
  final String? detail;
  final List<String> usedBy;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final palette = StudyPalette.of(context, tone);
    final border = BorderRadius.circular(11);
    final choice = Semantics(
      button: true,
      selected: selected,
      label: usedBy.isEmpty ? null : '已有${usedBy.length}门课使用',
      child: Material(
        color: selected ? palette.fill : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: border,
          side: BorderSide(
            color: selected ? palette.accent : c.border,
            width: .7,
          ),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: border,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
              child: Row(
                children: [
                  Container(
                    width: 18,
                    height: 18,
                    decoration: BoxDecoration(
                      color: palette.accent,
                      shape: BoxShape.circle,
                    ),
                    child: selected
                        ? Icon(
                            Icons.check_rounded,
                            size: 13,
                            color:
                                ThemeData.estimateBrightnessForColor(
                                      palette.accent,
                                    ) ==
                                    Brightness.dark
                                ? Colors.white
                                : Colors.black,
                          )
                        : null,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      label,
                      style: AppTypography.bodyMedium.copyWith(color: c.text),
                    ),
                  ),
                  if (detail != null)
                    Expanded(
                      child: Text(
                        detail!,
                        textAlign: TextAlign.end,
                        style: AppTypography.bodySmall.copyWith(
                          color: c.subtitle,
                        ),
                      ),
                    ),
                  if (usedBy.isNotEmpty) ...[
                    const SizedBox(width: 3),
                    Text(
                      '${usedBy.length}门',
                      style: AppTypography.bodySmall.copyWith(
                        color: c.subtitle,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (usedBy.isEmpty) return choice;
    return Tooltip(
      message: '${usedBy.join('、')}正在使用',
      excludeFromSemantics: true,
      child: choice,
    );
  }
}

Future<CourseAliasEditorResult?> showCourseAliasEditorSheet(
  BuildContext context, {
  required ResolvedCourseCardModel card,
}) => showStudyPanel(context, builder: (_) => _CourseAliasEditor(card: card));

class _CourseAliasEditor extends StatefulWidget {
  const _CourseAliasEditor({required this.card});

  final ResolvedCourseCardModel card;

  @override
  State<_CourseAliasEditor> createState() => _CourseAliasEditorState();
}

class _CourseAliasEditorState extends State<_CourseAliasEditor> {
  late final _controller = TextEditingController(text: widget.card.alias ?? '');

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final alias = _controller.text.trim();
    Navigator.of(context).pop(
      CourseAliasEditorResult(
        submitted: true,
        alias: alias.isEmpty ? null : alias,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => _WorkbenchEditor(
    header: StudyPanelHeader(title: '设置简称', subtitle: widget.card.course.name),
    footer: _EditorActions(onConfirm: _submit),
    body: TextField(
      controller: _controller,
      maxLength: 10,
      autofocus: true,
      textInputAction: TextInputAction.done,
      decoration: const InputDecoration(
        labelText: '课程简称',
        helperText: '留空使用课程原名',
      ),
      onSubmitted: (_) => _submit(),
    ),
  );
}

Future<bool?> showDiscardCourseEdits(BuildContext context) => showStudyPanel(
  context,
  maxWidth: 400,
  builder: (context) => _WorkbenchEditor(
    header: const StudyPanelHeader(title: '放弃本次整理？'),
    body: Text(
      '本次调整的课程顺序、图标、颜色和简称将丢失。',
      style: AppTypography.bodyMedium.copyWith(color: context.colors.subtitle),
    ),
    footer: _EditorActions(
      cancelLabel: '继续整理',
      confirmLabel: '放弃修改',
      destructive: true,
      onConfirm: () => Navigator.of(context).pop(true),
    ),
  ),
);

class _WorkbenchEditor extends StatelessWidget {
  const _WorkbenchEditor({
    required this.header,
    required this.body,
    this.bodyPadding = const EdgeInsets.fromLTRB(18, 4, 18, 8),
    this.footer,
  });

  final StudyPanelHeader header;
  final Widget body;
  final EdgeInsets bodyPadding;
  final Widget? footer;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      header,
      Flexible(
        child: SingleChildScrollView(padding: bodyPadding, child: body),
      ),
      ?footer,
    ],
  );
}

class _EditorActions extends StatelessWidget {
  const _EditorActions({
    required this.onConfirm,
    this.cancelLabel = '取消',
    this.confirmLabel = '完成',
    this.destructive = false,
  });

  final VoidCallback onConfirm;
  final String cancelLabel;
  final String confirmLabel;
  final bool destructive;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(18, 3, 18, 12),
    child: OverflowBar(
      alignment: MainAxisAlignment.end,
      spacing: 8,
      overflowSpacing: 4,
      children: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(cancelLabel),
        ),
        FilledButton(
          onPressed: onConfirm,
          style: destructive
              ? FilledButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.error,
                  foregroundColor: Theme.of(context).colorScheme.onError,
                )
              : null,
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
}
