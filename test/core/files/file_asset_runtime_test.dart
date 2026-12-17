import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:learn_y/core/database/database.dart' as db;
import 'package:learn_y/core/files/file_asset_runtime.dart';
import 'package:learn_y/core/files/file_models.dart';
import 'package:learn_y/core/files/file_preview_registry.dart';
import 'package:learn_y/core/services/file_download_service.dart';

void main() {
  group('FileAssetRuntimeResolver', () {
    const resolver = FileAssetRuntimeResolver();

    test('prefers transient downloading state over persisted state', () {
      final runtime = resolver.resolveCourseFile(
        _courseFile(
          localDownloadState: 'downloaded',
          localFilePath: '/disk/a.pdf',
        ),
        const {
          'file-1': FileDownloadState(
            fileId: 'file-1',
            status: DownloadStatus.downloading,
            progress: 0.35,
          ),
        },
      );

      expect(runtime.status, DownloadStatus.downloading);
      expect(runtime.progress, 0.35);
      expect(runtime.localPath, isNull);
    });

    test('uses persisted downloaded state when file exists in cache model', () {
      final runtime = resolver.resolveDetailItem(
        const FileDetailItem(
          cacheKey: 'asset-1',
          sourceKind: 'courseFile',
          persistedFileId: 'file-1',
          courseId: 'course-1',
          courseName: 'Course',
          title: 'notes.pdf',
          description: '',
          rawSize: 0,
          size: '12 KB',
          uploadTime: '',
          fileType: 'pdf',
          downloadUrl: 'https://example.com/file',
          previewUrl: 'https://example.com/preview',
          markedImportant: false,
          isNew: false,
          supportsReadState: true,
          localDownloadState: 'downloaded',
          localFilePath: '/disk/notes.pdf',
        ),
        const {},
      );

      expect(runtime.isDownloaded, isTrue);
      expect(runtime.localPath, '/disk/notes.pdf');
    });

    test('treats cached attachment registry as downloaded source of truth', () {
      final runtime = resolver.resolveAttachment(
        assetKey: 'attachment-1',
        cachedAsset: const db.CachedAsset(
          assetKey: 'attachment-1',
          courseId: 'course-1',
          title: 'attachment.pdf',
          fileType: 'pdf',
          localPath: '/disk/attachment.pdf',
          fileSizeBytes: 42,
          updatedAt: '2026-03-21T12:00:00.000',
          sourceKind: 'notification',
        ),
        trackedStates: const {},
      );

      expect(runtime.isDownloaded, isTrue);
      expect(runtime.localPath, '/disk/attachment.pdf');
      expect(runtime.hasUpdate, isFalse);
    });

    test('requires a downloaded copy and a strictly newer upload time', () {
      const localTime = '2026-03-21T10:00:00Z';
      final outcomes = {
        '2026-03-21T10:00:01Z': true,
        '2026-03-21T18:00:00+08:00': false,
        '2026-03-21T09:59:59Z': false,
        'unknown': false,
        '': false,
      };
      for (final MapEntry(key: uploadTime, value: hasUpdate)
          in outcomes.entries) {
        final file = _courseFile(
          localDownloadState: 'downloaded',
          localFilePath: '/disk/a.pdf',
          localVersionTime: localTime,
          uploadTime: uploadTime,
        );
        final detail = FileDetailItem.fromCourseFile(
          file,
          courseName: 'Course',
        );
        expect(resolver.resolveCourseFile(file, const {}).hasUpdate, hasUpdate);
        expect(
          resolver.resolveDetailItem(detail, const {}).hasUpdate,
          hasUpdate,
        );
      }
      final unavailable = _courseFile(localVersionTime: localTime);
      expect(
        resolver.resolveCourseFile(unavailable, const {}).hasUpdate,
        isFalse,
      );
    });

    test(
      'exposes the old course file during a replacement and after failure',
      () {
        final file = _courseFile(
          localDownloadState: 'downloaded',
          localFilePath: '/disk/old.pdf',
          localVersionTime: '2026-03-20 12:00:00',
        );
        final updating = resolver.resolveCourseFile(file, const {
          'file-1': FileDownloadState(
            fileId: 'file-1',
            status: DownloadStatus.downloading,
            progress: 0.5,
            isUpdating: true,
            contentRevision: 1,
          ),
        });
        expect(updating.isUpdating, isTrue);
        expect(updating.hasUpdate, isTrue);
        expect(updating.localPath, '/disk/old.pdf');
        expect(updating.progress, 0.5);
        expect(updating.contentRevision, 1);

        final failed = resolver.resolveCourseFile(file, const {
          'file-1': FileDownloadState(
            fileId: 'file-1',
            status: DownloadStatus.downloaded,
            errorMessage: 'download failed',
            contentRevision: 1,
          ),
        });
        expect(failed.isDownloaded, isTrue);
        expect(failed.isUpdating, isFalse);
        expect(failed.hasUpdate, isTrue);
        expect(failed.localPath, '/disk/old.pdf');
        expect(failed.errorMessage, 'download failed');
        expect(failed.contentRevision, 1);
      },
    );

    test(
      'uses the published version before the database stream catches up',
      () {
        final stale = _courseFile(
          localDownloadState: 'downloaded',
          localFilePath: '/disk/old.pdf',
          localVersionTime: '2026-03-20 12:00:00',
        );
        final moved = stale.copyWith(
          localFilePath: const Value('/moved/new.pdf'),
          localVersionTime: Value(stale.uploadTime),
        );
        final tracked = {
          'file-1': FileDownloadState(
            fileId: 'file-1',
            status: DownloadStatus.downloaded,
            localPath: '/disk/new.pdf',
            localVersionTime: stale.uploadTime,
            contentRevision: 2,
          ),
        };
        final published = resolver.resolveCourseFile(stale, tracked);
        expect(published.hasUpdate, isFalse);
        expect(published.localPath, '/disk/new.pdf');
        expect(published.contentRevision, 2);
        final relocated = resolver.resolveCourseFile(moved, tracked);
        expect(relocated.hasUpdate, isFalse);
        expect(relocated.localPath, '/moved/new.pdf');
        expect(relocated.contentRevision, 2);
      },
    );
  });

  group('FilePreviewRegistry', () {
    const registry = FilePreviewRegistry();

    test('maps supported extensions to inline preview capabilities', () {
      expect(
        registry.describe(fileName: 'slides.pdf').capability,
        FilePreviewCapability.pdf,
      );
      expect(
        registry.describe(fileName: 'slides.pdf').canInlinePreview,
        isTrue,
      );
      expect(
        registry.describe(fileName: 'photo.JPG').capability,
        FilePreviewCapability.image,
      );
      expect(registry.describe(fileName: 'photo.JPG').canInlinePreview, isTrue);
      expect(
        registry.describe(fileName: 'notes.md').capability,
        FilePreviewCapability.text,
      );
      expect(registry.describe(fileName: 'notes.md').canInlinePreview, isTrue);
      expect(
        registry.describe(fileName: 'lecture.docx').capability,
        FilePreviewCapability.document,
      );
      expect(
        registry.describe(fileName: 'lecture.docx').canInlinePreview,
        isFalse,
      );
      expect(
        registry.describe(fileName: 'grades.xlsx').capability,
        FilePreviewCapability.spreadsheet,
      );
      expect(
        registry.describe(fileName: 'grades.xlsx').canInlinePreview,
        isFalse,
      );
      expect(
        registry.describe(fileName: 'courseware.pptx').capability,
        FilePreviewCapability.presentation,
      );
      expect(
        registry.describe(fileName: 'courseware.pptx').canInlinePreview,
        isFalse,
      );
      expect(
        registry.describe(fileName: 'materials.zip').capability,
        FilePreviewCapability.archive,
      );
      expect(
        registry.describe(fileName: 'materials.zip').canInlinePreview,
        isTrue,
      );
      expect(
        registry.describe(fileName: 'legacy.doc').capability,
        FilePreviewCapability.document,
      );
      expect(
        registry.describe(fileName: 'legacy.xls').capability,
        FilePreviewCapability.spreadsheet,
      );
      expect(
        registry.describe(fileName: 'legacy.ppt').capability,
        FilePreviewCapability.presentation,
      );
    });

    test('previews RAR from both the title and the school type field', () {
      expect(
        registry.describe(fileName: '课件.RAR').capability,
        FilePreviewCapability.archive,
      );
      expect(
        registry.describe(fileName: '课件', fileType: 'rar').canInlinePreview,
        isTrue,
      );
    });

    test('falls back to no preview for unsupported formats', () {
      final descriptor = registry.describe(
        fileName: 'legacy.7z',
        fileType: '7z',
      );

      expect(descriptor.capability, FilePreviewCapability.none);
      expect(descriptor.canInlinePreview, isFalse);
    });
  });
}

db.CourseFile _courseFile({
  String localDownloadState = 'none',
  String? localFilePath,
  String? localVersionTime,
  String uploadTime = '2026-03-21T12:00:00.000',
}) {
  return db.CourseFile(
    id: 'file-1',
    courseId: 'course-1',
    fileId: 'remote-1',
    title: 'notes.pdf',
    description: '',
    rawSize: 1024,
    size: '1 KB',
    uploadTime: uploadTime,
    fileType: 'pdf',
    downloadUrl: 'https://example.com/file',
    previewUrl: 'https://example.com/preview',
    isNew: false,
    markedImportant: false,
    visitCount: 0,
    downloadCount: 0,
    localDownloadState: localDownloadState,
    localFilePath: localFilePath,
    localVersionTime: localVersionTime,
  );
}
