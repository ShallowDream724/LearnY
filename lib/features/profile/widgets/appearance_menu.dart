import 'package:flutter/material.dart';

import '../../../core/design/app_theme_colors.dart';
import '../../../core/design/study_menu_anchor.dart';

class AppearanceMenu extends StatelessWidget {
  const AppearanceMenu({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final String value;
  final ValueChanged<String> onChanged;
  static const _labels = {'system': '跟随系统', 'light': '浅色', 'dark': '深色'};

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return StudyMenuButton<String>(
      tooltip: '选择外观',
      onSelected: onChanged,
      items: [
        for (final option in _labels.entries)
          StudyMenuItem(
            value: option.key,
            label: option.value,
            checked: value == option.key,
          ),
      ],
      builder: (focusNode, open) => TextButton(
        key: const ValueKey('appearance-menu-button'),
        focusNode: focusNode,
        onPressed: open,
        style: TextButton.styleFrom(
          backgroundColor: c.surface.withAlpha(190),
          foregroundColor: c.text,
          overlayColor: c.text,
          side: BorderSide(color: c.border, width: 0.5),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
          minimumSize: const Size(112, 40),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_labels[value] ?? _labels['system']!),
            const SizedBox(width: 8),
            Icon(Icons.unfold_more_rounded, size: 16, color: c.subtitle),
          ],
        ),
      ),
    );
  }
}
