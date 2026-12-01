import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learn_y/core/design/theme.dart';
import 'package:learn_y/core/files/file_asset_actions.dart';
import 'package:learn_y/core/files/file_models.dart';
import 'package:learn_y/core/files/file_preview_registry.dart';
import 'package:learn_y/core/files/preview/file_preview_models.dart';
import 'package:learn_y/core/files/preview/file_preview_preparation_service.dart';
import 'package:learn_y/core/services/file_download_service.dart';
import 'package:learn_y/features/files/file_detail_screen.dart';
import 'package:learn_y/features/files/providers/file_bookmark_providers.dart';
import 'package:learn_y/features/files/providers/file_queries.dart';
import 'package:learn_y/features/files/widgets/file_card.dart';
import 'package:learn_y/features/files/widgets/file_preview_view.dart';

void main() {
  testWidgets('row action compares the file without opening the detail', (
    tester,
  ) async {
    late _TestDownloads downloads;
    var opened = false;
    await tester.pumpWidget(
      _app(
        onDownloads: (value) => downloads = value,
        home: Scaffold(
          body: FileCard(item: _file, onTap: () => opened = true),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(downloads.updateCount, 0);
    expect(find.text('待更新'), findsOneWidget);
    expect(find.text('已下载'), findsNothing);
    await tester.tap(find.byTooltip('更新文件'));
    await tester.tap(find.byTooltip('更新文件'));
    await tester.pump();
    expect(opened, isFalse);
    expect(find.text('更新中'), findsOneWidget);
    expect(downloads.updateCount, 1);

    downloads.finish(FileUpdateResult.unchanged);
    await tester.pumpAndSettle();

    expect(find.text('新旧文件完全相同。'), findsOneWidget);
    expect(find.text('已下载'), findsOneWidget);
    expect(find.text('待更新'), findsNothing);
    expect(find.byTooltip('更新文件'), findsNothing);
  });

  testWidgets(
    'detail retains the old file on failure and shows a replacement',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 700);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      late _TestDownloads downloads;
      await tester.pumpWidget(
        _app(
          onDownloads: (value) => downloads = value,
          textScaler: const TextScaler.linear(1.8),
          home: FileDetailScreen(routeData: _file.routeData),
        ),
      );
      await tester.pumpAndSettle();

      expect(downloads.updateCount, 0);
      expect(find.text('网络学堂上的文件有更新'), findsOneWidget);
      expect(find.text('旧版讲义'), findsOneWidget);
      final initialPath = tester
          .widget<FilePreviewView>(find.byType(FilePreviewView))
          .localPath;

      await tester.tap(find.text('更新'));
      await tester.pump();
      expect(find.text('正在更新...'), findsOneWidget);
      expect(find.byType(FilePreviewView), findsNothing);

      downloads.fail();
      await tester.pumpAndSettle();
      expect(find.text('文件更新失败，请重试。'), findsOneWidget);
      expect(find.text('旧版讲义'), findsOneWidget);
      expect(find.text('更新'), findsOneWidget);

      await tester.tap(find.text('更新'));
      await tester.pump();
      downloads.finish(FileUpdateResult.replaced);
      await tester.pumpAndSettle();

      expect(downloads.updateCount, 2);
      expect(find.text('文件已更新，与旧版不同。旧版已保留。'), findsOneWidget);
      expect(find.text('新版讲义'), findsOneWidget);
      expect(find.text('网络学堂上的文件有更新'), findsNothing);
      final preview = tester.widget<FilePreviewView>(
        find.byType(FilePreviewView),
      );
      expect(preview.localPath, initialPath);
      expect(preview.contentRevision, 1);
      expect(tester.takeException(), isNull);
    },
  );
}

Widget _app({
  required Widget home,
  required ValueChanged<_TestDownloads> onDownloads,
  TextScaler textScaler = TextScaler.noScaling,
}) {
  return ProviderScope(
    overrides: [
      fileDownloadProvider.overrideWith((ref) {
        final notifier = _TestDownloads(ref);
        onDownloads(notifier);
        return notifier;
      }),
      fileDetailItemProvider.overrideWith((ref, route) => Stream.value(_file)),
      fileBookmarkStateProvider.overrideWith((ref, key) => Stream.value(false)),
      fileAssetActionsProvider.overrideWith(_TestActions.new),
      filePreviewPreparationServiceProvider.overrideWith(
        (ref) => _TestPreview(
          ref.read(fileDownloadProvider.notifier) as _TestDownloads,
        ),
      ),
    ],
    child: MaterialApp(
      theme: AppTheme.light,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: textScaler),
        child: child!,
      ),
      home: home,
    ),
  );
}

const _file = FileDetailItem(
  cacheKey: 'handout',
  sourceKind: 'courseFile',
  persistedFileId: 'handout',
  courseId: 'english',
  courseName: '英语',
  title: '课堂讲义.txt',
  description: '',
  rawSize: 42,
  size: '42 B',
  uploadTime: '2026-09-02 10:00:00',
  fileType: 'txt',
  downloadUrl: 'https://example.com/handout',
  previewUrl: '',
  markedImportant: false,
  isNew: false,
  supportsReadState: true,
  localDownloadState: 'downloaded',
  localFilePath: '/files/handout.txt',
  localVersionTime: '2026-09-01 10:00:00',
);

class _TestActions extends FileAssetActions {
  _TestActions(super.ref);

  @override
  Future<String> ensureAvailable(FileDetailItem item) async =>
      item.localFilePath!;
}

class _TestDownloads extends FileDownloadNotifier {
  _TestDownloads(super.ref);

  int updateCount = 0;
  String content = '旧版讲义';
  late Completer<FileUpdateResult> _update;

  @override
  Future<FileUpdateResult> updateCourseFile(FileDetailItem item) {
    updateCount++;
    _update = Completer<FileUpdateResult>();
    state = {
      item.cacheKey: FileDownloadState(
        fileId: item.cacheKey,
        status: DownloadStatus.downloading,
        isUpdating: true,
        localPath: item.localFilePath,
        localVersionTime: item.localVersionTime,
      ),
    };
    return _update.future;
  }

  void finish(FileUpdateResult result) {
    final replaced = result == FileUpdateResult.replaced;
    if (replaced) content = '新版讲义';
    state = {
      _file.cacheKey: FileDownloadState(
        fileId: _file.cacheKey,
        status: DownloadStatus.downloaded,
        localPath: _file.localFilePath,
        localVersionTime: _file.uploadTime,
        contentRevision: replaced ? 1 : null,
      ),
    };
    _update.complete(result);
  }

  void fail() {
    state = {
      _file.cacheKey: FileDownloadState(
        fileId: _file.cacheKey,
        status: DownloadStatus.downloaded,
        localPath: _file.localFilePath,
        localVersionTime: _file.localVersionTime,
        errorMessage: 'offline',
      ),
    };
    _update.completeError(StateError('offline'));
  }
}

class _TestPreview implements FilePreviewPreparationService {
  _TestPreview(this.downloads);

  final _TestDownloads downloads;

  @override
  int get maxTextCharacters => 100000;

  @override
  Future<PreparedFilePreview> prepare({
    required FileDetailItem item,
    required String localPath,
  }) async => TextPreparedFilePreview(
    descriptor: const FilePreviewRegistry().describeItem(item),
    content: downloads.content,
    isTruncated: false,
  );
}
