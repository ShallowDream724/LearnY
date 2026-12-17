import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learn_y/core/design/theme.dart';
import 'package:learn_y/features/search/providers/search_models.dart';
import 'package:learn_y/features/search/widgets/search_result_sections.dart';

void main() {
  testWidgets('group divider and toggle reach the right edge at both widths', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    var toggleCount = 0;
    for (final width in [320.0, 928.0]) {
      tester.view.physicalSize = Size(width, 480);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: SearchSectionHeader(
                section: buildExactSectionMeta(SearchResultKind.homework),
                count: 2,
                collapsed: false,
                onTap: () => toggleCount++,
              ),
            ),
          ),
        ),
      );

      final header = tester.getRect(find.byType(SearchSectionHeader));
      final divider = tester.getRect(find.byType(Divider));
      final toggle = find.byIcon(Icons.expand_less_rounded);
      expect(tester.getRect(toggle).right, header.right);
      expect(divider.left, header.left);
      expect(divider.right, header.right);
      await tester.tap(toggle);
      await tester.tapAt(Offset(header.left + 2, header.center.dy));
      await tester.pumpAndSettle();
    }
    expect(toggleCount, 4);
  });

  testWidgets('narrow file results keep the suffix and corresponding glyph', (
    tester,
  ) async {
    final title = '${'实验报告' * 16}.PDF';
    final section = buildExactSectionMeta(SearchResultKind.courseFile);
    SearchResult result(String name, String extension) => SearchResult(
      key: name,
      kind: SearchResultKind.courseFile,
      navigationType: SearchNavigationType.fileDetail,
      id: name,
      courseId: 'course-1',
      courseName: '分子生物学',
      title: name,
      subtitle: '分子生物学 · 32 KB',
      section: section,
      fileExtension: extension,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: SizedBox(
            width: 280,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final item in [
                  result(title, 'pdf'),
                  result('实验材料.zip', 'zip'),
                  result('课程资料', ''),
                ])
                  SearchResultTile(result: item, onTap: () {}),
              ],
            ),
          ),
        ),
      ),
    );

    expect(find.byIcon(Icons.picture_as_pdf_rounded), findsOneWidget);
    expect(find.byIcon(Icons.folder_zip_rounded), findsOneWidget);
    expect(find.byIcon(Icons.insert_drive_file_rounded), findsOneWidget);
    expect(find.text('.PDF'), findsOneWidget);
    expect(find.text('实验材料.zip'), findsOneWidget);
    expect(find.text('课程资料'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
