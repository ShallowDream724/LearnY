import 'package:flutter_test/flutter_test.dart';
import 'package:learn_y/core/database/database.dart' as db;
import 'package:learn_y/core/files/file_models.dart';
import 'package:learn_y/features/search/providers/search_engine.dart';
import 'package:learn_y/features/search/providers/search_models.dart';
import 'package:learn_y/features/search/providers/search_result_factory.dart';

void main() {
  test('assigns distinct attachment identities for legacy payloads', () {
    const legacyAttachmentJson =
        '{"id":"shared-attachment","name":"PCR-资料.pdf","downloadUrl":"https://example.com/download","previewUrl":"https://example.com/preview","size":"32 KB"}';

    const notification = db.Notification(
      id: 'notification-1',
      courseId: 'course-1',
      title: '实验通知',
      content: '',
      publisher: '教师',
      publishTime: '0',
      hasRead: false,
      hasReadLocal: false,
      markedImportant: false,
      isFavorite: false,
      attachmentJson: legacyAttachmentJson,
    );

    const homework = db.Homework(
      id: 'homework-1',
      courseId: 'course-1',
      baseId: 'base-1',
      title: 'PCR 作业',
      deadline: '0',
      submitted: true,
      graded: false,
      isLateSubmission: false,
      isFavorite: false,
      submittedAttachmentJson: legacyAttachmentJson,
    );

    final notificationDoc = buildNotificationAttachmentSearchDocument(
      notification,
      courseName: '分子生物学',
      bookmarkKeys: const <String>{},
      cachedAssetKeys: const <String>{},
    );
    final submittedDoc =
        buildHomeworkAttachmentSearchDocuments(
          homework,
          courseName: '分子生物学',
          bookmarkKeys: const <String>{},
          cachedAssetKeys: const <String>{},
        ).singleWhere(
          (document) =>
              document.result.kind ==
              SearchResultKind.homeworkSubmittedAttachment,
        );

    expect(notificationDoc, isNotNull);
    expect(notificationDoc!.result.title, 'PCR-资料.pdf');
    expect(notificationDoc.result.fileExtension, 'pdf');
    expect(
      notificationDoc.result.fileRouteData?.attachment?.kind,
      FileAttachmentKind.notification,
    );
    expect(
      notificationDoc.result.fileRouteData?.assetKey,
      'notification:course-1:shared-attachment',
    );
    expect(
      submittedDoc.result.fileRouteData?.attachment?.kind,
      FileAttachmentKind.homeworkSubmitted,
    );
    expect(
      submittedDoc.result.fileRouteData?.assetKey,
      'homeworkSubmitted:course-1:shared-attachment',
    );
    expect(submittedDoc.result.fileExtension, 'pdf');
  });

  test('resolves searchable file names and types from stored course data', () {
    const file = db.CourseFile(
      id: 'file-1',
      courseId: 'course-1',
      fileId: 'remote-1',
      title: '实验报告',
      description: '',
      rawSize: 0,
      size: '',
      uploadTime: '0',
      fileType: ' .PDF ',
      downloadUrl: '',
      previewUrl: '',
      isNew: false,
      markedImportant: false,
      visitCount: 0,
      downloadCount: 0,
      localDownloadState: 'none',
    );

    SearchDocument document(db.CourseFile file) =>
        buildCourseFileSearchDocument(
          file,
          courseName: '分子生物学',
          bookmarkKeys: const <String>{},
          cachedAssetKeys: const <String>{},
        );

    final pdf = document(file);
    final pdfWithSuffix = document(file.copyWith(title: '实验报告.PDF'));
    final pdfWithVersion = document(file.copyWith(title: '实验报告 2.1'));
    final zip = document(file.copyWith(title: '实验材料.ZIP', fileType: ''));
    final unknown = document(file.copyWith(fileType: ''));

    expect(pdf.result.title, '实验报告.pdf');
    expect(pdfWithSuffix.result.title, '实验报告.PDF');
    expect(pdfWithVersion.result.title, '实验报告 2.1.pdf');
    expect(zip.result.title, '实验材料.ZIP');
    expect(zip.result.fileExtension, 'zip');
    expect(unknown.result.title, '实验报告');
    expect(unknown.result.fileExtension, isEmpty);

    const engine = SearchEngine();
    final keywordResult = engine.search(documents: [pdf], query: '实验报告').single;
    expect(keywordResult.title, '实验报告.pdf');
    expect(keywordResult.fileExtension, 'pdf');
    final formatResult = engine.search(documents: [zip], query: 'zip').single;
    expect(formatResult.title, '实验材料.ZIP');
    expect(formatResult.fileExtension, 'zip');
  });
}
