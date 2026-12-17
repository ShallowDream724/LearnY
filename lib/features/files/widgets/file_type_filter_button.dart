import 'package:flutter/material.dart';

import '../../../core/design/file_type_utils.dart';
import '../../../core/design/study_menu_anchor.dart';

class FileTypeFilterButton extends StatelessWidget {
  const FileTypeFilterButton({
    super.key,
    required this.currentFilter,
    required this.typeCounts,
    required this.onChanged,
  });
  final String? currentFilter;
  final Map<String, int> typeCounts;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final types = typeCounts.keys.toList()..sort();
    return StudyMenuButton<String?>(
      tooltip: '筛选文件类型',
      enabled: types.isNotEmpty || currentFilter != null,
      onSelected: onChanged,
      items: [
        StudyMenuItem(
          value: null,
          label: '全部类型',
          icon: Icons.layers_outlined,
          checked: currentFilter == null,
        ),
        for (final type in types)
          StudyMenuItem(
            value: type,
            label: type.toUpperCase(),
            count: typeCounts[type],
            icon: FileTypeUtils.icon(type),
            iconColor: FileTypeUtils.color(type),
            checked: currentFilter == type,
          ),
      ],
      builder: (focusNode, open) => OutlinedButton.icon(
        focusNode: focusNode,
        onPressed: open,
        icon: const Icon(Icons.filter_list_rounded, size: 18),
        label: Text(currentFilter?.toUpperCase() ?? '全部类型'),
      ),
    );
  }
}
