import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/design/app_materials.dart';
import '../../../core/design/app_theme_colors.dart';
import '../../../core/design/course_icons/course_icon.dart';
import '../../../core/design/course_icons/course_icon_catalog.dart';
import '../../../core/design/responsive.dart';
import '../../../core/design/study_panel.dart';
import '../../../core/design/typography.dart';

@immutable
class CourseIconPickerResult {
  const CourseIconPickerResult({
    required this.submitted,
    required this.iconKey,
  });
  final bool submitted;
  final String? iconKey;
}

Future<CourseIconPickerResult?> showCourseIconPickerSheet(
  BuildContext context, {
  required String? selectedIconKey,
  String courseName = '',
  String courseId = '',
  String? accentKey,
}) => showStudyPanel(
  context,
  maxWidth: 680,
  builder: (context) => SizedBox(
    width: 680,
    height: math.min(700, MediaQuery.sizeOf(context).height * .78),
    child: CourseIconPicker(
      selectedIconKey: selectedIconKey,
      courseName: courseName,
      courseId: courseId,
      accentKey: accentKey,
    ),
  ),
);

class CourseIconPicker extends StatefulWidget {
  const CourseIconPicker({
    super.key,
    required this.selectedIconKey,
    required this.courseName,
    required this.courseId,
    this.accentKey,
  });
  final String? selectedIconKey;
  final String courseName;
  final String courseId;
  final String? accentKey;

  @override
  State<CourseIconPicker> createState() => _CourseIconPickerState();
}

class _CourseIconPickerState extends State<CourseIconPicker> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  String? _group;

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _filterChanged() {
    setState(() {});
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _select(String? key) => Navigator.of(
    context,
  ).pop(CourseIconPickerResult(submitted: true, iconKey: key));

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final accent = StudyPalette.of(
      context,
      StudyPalette.course(
        context,
        widget.courseId,
        accentKey: widget.accentKey,
      ),
    ).accent;
    final selected = courseIconFor(
      key: widget.selectedIconKey,
      courseName: widget.courseName,
    );
    final query = _search.text.trim();
    final visible = courseIconOptions
        .where(
          (icon) =>
              (_group == null || icon.group == _group) && icon.matches(query),
        )
        .toList(growable: false);
    final showDefault = query.isEmpty && _group == null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StudyPanelHeader(
          title: '课程图标',
          subtitle: widget.courseName,
          leading: CourseIcon(option: selected, color: accent, size: 34),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: TextField(
            controller: _search,
            onChanged: (_) => _filterChanged(),
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: '搜索图标',
              prefixIcon: const Icon(Icons.search_rounded, size: 20),
              suffixIcon: query.isEmpty
                  ? null
                  : IconButton(
                      tooltip: '清空搜索',
                      icon: const Icon(Icons.close_rounded, size: 18),
                      onPressed: () {
                        _search.clear();
                        _filterChanged();
                      },
                    ),
            ),
          ),
        ),
        _buildGroups(context, accent),
        Expanded(
          child: visible.isEmpty
              ? Center(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '没有找到图标',
                          style: AppTypography.bodyMedium.copyWith(
                            color: c.subtitle,
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextButton(
                          onPressed: () {
                            _search.clear();
                            _group = null;
                            _filterChanged();
                          },
                          child: const Text('显示全部'),
                        ),
                      ],
                    ),
                  ),
                )
              : LayoutBuilder(
                  builder: (context, constraints) {
                    final textScale = MediaQuery.textScalerOf(context);
                    final columns =
                        ((constraints.maxWidth - 36) / textScale.scale(82))
                            .floor()
                            .clamp(2, 7);
                    final cellHeight = 64 + textScale.scale(13) * 1.4;
                    return Scrollbar(
                      controller: _scroll,
                      thumbVisibility: usesDesktopControls(context),
                      child: GridView.builder(
                        controller: _scroll,
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        padding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: columns,
                          mainAxisExtent: cellHeight,
                          mainAxisSpacing: 8,
                          crossAxisSpacing: 8,
                        ),
                        itemCount: visible.length + (showDefault ? 1 : 0),
                        itemBuilder: (context, index) {
                          final isDefault = showDefault && index == 0;
                          final option = isDefault
                              ? defaultCourseIcon(widget.courseName)
                              : visible[index - (showDefault ? 1 : 0)];
                          final label = isDefault ? '默认' : option.label;
                          final active = isDefault
                              ? widget.selectedIconKey == null
                              : widget.selectedIconKey == option.key;
                          return _IconChoice(
                            key: ValueKey(
                              isDefault ? 'default-icon' : option.key,
                            ),
                            label: label,
                            option: option,
                            accent: accent,
                            selected: active,
                            onTap: () => _select(isDefault ? null : option.key),
                          );
                        },
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildGroups(BuildContext context, Color accent) {
    final choices = [
      for (final group in [null, ...courseIconGroups])
        ChoiceChip(
          label: Text(group ?? '全部'),
          labelStyle: AppTypography.labelMedium.copyWith(
            color: group == _group ? accent : context.colors.subtitle,
          ),
          selected: group == _group,
          selectedColor: accent.withAlpha(context.isDark ? 40 : 20),
          side: BorderSide(
            color: group == _group ? accent.withAlpha(95) : Colors.transparent,
            width: .7,
          ),
          showCheckmark: false,
          onSelected: (_) {
            _group = group;
            _filterChanged();
          },
        ),
    ];
    const padding = EdgeInsets.fromLTRB(18, 4, 18, 10);
    if (MediaQuery.sizeOf(context).width >= 720 &&
        MediaQuery.textScalerOf(context).scale(13) <= 16) {
      return Padding(
        padding: padding,
        child: Wrap(spacing: 8, runSpacing: 4, children: choices),
      );
    }
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: padding,
      child: Row(
        children: [
          for (final choice in choices)
            Padding(padding: const EdgeInsets.only(right: 8), child: choice),
        ],
      ),
    );
  }
}

class _IconChoice extends StatelessWidget {
  const _IconChoice({
    super.key,
    required this.label,
    required this.option,
    required this.accent,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final CourseIconOption option;
  final Color accent;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final border = BorderRadius.circular(14);
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: Tooltip(
        message: label,
        child: Material(
          color: selected
              ? accent.withAlpha(context.isDark ? 28 : 15)
              : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: border,
            side: BorderSide(
              color: selected ? accent.withAlpha(140) : Colors.transparent,
              width: .8,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            borderRadius: border,
            child: ExcludeSemantics(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  CourseIcon(option: option, color: accent),
                  const SizedBox(height: 8),
                  Text(
                    label,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.bodySmall.copyWith(
                      color: selected ? accent : context.colors.text,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
