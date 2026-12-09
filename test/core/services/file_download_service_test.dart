import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learn_y/core/api/learn_api.dart';
import 'package:learn_y/core/auth/auth_relogin_models.dart';
import 'package:learn_y/core/auth/session_recovery_coordinator.dart';
import 'package:learn_y/core/database/database.dart';
import 'package:learn_y/core/files/cached_asset_repository.dart';
import 'package:learn_y/core/files/file_models.dart';
import 'package:learn_y/core/providers/api_client_provider.dart';
import 'package:learn_y/core/providers/app_providers.dart';
import 'package:learn_y/core/services/file_download_service.dart';
import 'package:learn_y/core/services/file_storage_workspace_service.dart';

void main() {
  group('DownloadedPayloadInspector', () {
    const inspector = DownloadedPayloadInspector();

    test('rejects session-expired html payloads for non-html files', () async {
      final file = await _writeTempFile(
        '<html><title>登录超时</title><div class="bground">'
        '<p class="infoo">您未登录或登录失效</p></div></html>',
      );

      addTearDown(() async {
        if (await file.exists()) {
          await file.delete();
        }
      });

      final result = await inspector.inspect(
        file: file,
        headers: Headers.fromMap({
          Headers.contentTypeHeader: ['text/html; charset=utf-8'],
        }),
        statusCode: 200,
        expectedFileType: 'pdf',
      );

      expect(result.isValid, isFalse);
      expect(result.looksLikeSessionExpired, isTrue);
    });

    test('allows normal small text payloads for text files', () async {
      final file = await _writeTempFile('hello from learny');

      addTearDown(() async {
        if (await file.exists()) {
          await file.delete();
        }
      });

      final result = await inspector.inspect(
        file: file,
        headers: Headers.fromMap({
          Headers.contentTypeHeader: ['text/plain; charset=utf-8'],
        }),
        statusCode: 200,
        expectedFileType: 'txt',
      );

      expect(result.isValid, isTrue);
      expect(result.looksLikeSessionExpired, isFalse);
    });

    test(
      'ordinary HTML does not request credentials; expiry does even for HTML attachments',
      () async {
        final file = await _writeTempFile('');
        addTearDown(() => file.parent.delete(recursive: true));
        for (final sample in [
          (
            '<html><p>统一身份认证教程</p><script>location.href="lesson.html"</script></html>',
            'pdf',
            false,
            false,
          ),
          (
            '<html><form id="theform">Example</form></html>',
            'html',
            true,
            false,
          ),
          ('<html><title>登录超时</title></html>', 'html', false, true),
          ('<html><title>登录页 -清华大学网络学堂</title></html>', 'html', true, false),
          (
            '<html><title>课程附件</title>'
                '<script src="/res/js/common/login.js"></script></html>',
            'html',
            true,
            false,
          ),
          (
            '<html><title>登录页 -清华大学网络学堂</title>'
                '<script src="/res/js/common/login.js"></script></html>',
            'html',
            false,
            true,
          ),
        ]) {
          await file.writeAsString(sample.$1);
          final result = await inspector.inspect(
            file: file,
            headers: Headers.fromMap({
              'content-type': ['text/html'],
            }),
            statusCode: 200,
            expectedFileType: sample.$2,
          );
          expect(result.isValid, sample.$3);
          expect(result.looksLikeSessionExpired, sample.$4);
        }
        final forbidden = await inspector.inspect(
          file: file,
          headers: Headers(),
          statusCode: 403,
        );
        expect(forbidden.looksLikeSessionExpired, isTrue);
      },
    );

    test('recognizes the public login path only on the Learn origin', () async {
      final file = await _writeTempFile('<html><title>课程附件</title></html>');
      addTearDown(() => file.parent.delete(recursive: true));

      for (final (url, expired) in [
        ('https://learn.tsinghua.edu.cn/f/login?locale=zh', true),
        ('https://learn.tsinghua.edu.cn/f/login-guide', false),
        ('http://learn.tsinghua.edu.cn/f/login', false),
        ('https://learn.tsinghua.edu.cn:8443/f/login', false),
        ('https://other.tsinghua.edu.cn/f/login', false),
      ]) {
        final result = await inspector.inspect(
          file: file,
          headers: Headers.fromMap({
            Headers.contentTypeHeader: ['text/html'],
          }),
          statusCode: 200,
          expectedFileType: 'html',
          responseUri: Uri.parse(url),
        );
        expect(result.isValid, !expired, reason: url);
        expect(result.looksLikeSessionExpired, expired, reason: url);
      }
    });
  });

  group('FileDownloadNotifier', () {
    test('recovers a download redirected to the relative login URL', () async {
      final recovery = _DownloadSessionRecovery();
      final fixture = await _DownloadFixture.create(recovery: recovery);
      addTearDown(fixture.dispose);
      fixture.api.setCSRFToken('expired-csrf');

      await fixture.notifier.downloadAsset(
        assetKey: 'asset-1',
        courseId: 'course-a',
        downloadUrl: 'https://learn.tsinghua.edu.cn/b/attachment/session-expiry',
        fileName: 'lecture.pdf',
        fileType: 'pdf',
      );

      expect(recovery.calls, 1);
      final ready = fixture.notifier.getFileState('asset-1');
      expect(ready.status, DownloadStatus.downloaded);
      expect(
        await File(ready.localPath!).readAsString(),
        'replacement payload',
      );
    });

    test(
      'transfer progress never publishes an unreadable preview path',
      () async {
        final fixture = await _DownloadFixture.create();
        addTearDown(fixture.dispose);
        final progressStates = <FileDownloadState>[];
        final subscription = fixture.container.listen(fileDownloadProvider, (
          _,
          next,
        ) {
          final state = next['asset-1'];
          if (state?.status == DownloadStatus.downloading &&
              state!.progress > 0) {
            progressStates.add(state);
          }
        });
        addTearDown(subscription.close);

        await fixture.notifier.downloadAsset(
          assetKey: 'asset-1',
          courseId: 'course-a',
          downloadUrl: 'https://example.test/first',
          fileName: 'lecture.pdf',
          fileType: 'pdf',
        );
        expect(progressStates, isNotEmpty);
        expect(
          progressStates.every((state) => state.localPath == null),
          isTrue,
        );
        final ready = fixture.notifier.getFileState('asset-1');
        expect(ready.status, DownloadStatus.downloaded);
        expect(await File(ready.localPath!).readAsString(), 'first payload');
      },
    );

    test(
      'concurrent same-title downloads only number actual collisions',
      () async {
        final fixture = await _DownloadFixture.create();
        addTearDown(fixture.dispose);

        await Future.wait([
          fixture.notifier.downloadAsset(
            assetKey: 'notification:course-a:asset-1',
            courseId: 'course-a',
            downloadUrl: 'https://example.test/first',
            fileName: 'lecture.pdf',
            fileType: 'pdf',
          ),
          fixture.notifier.downloadAsset(
            assetKey: 'notification:course-a:asset-2',
            courseId: 'course-a',
            downloadUrl: 'https://example.test/second',
            fileName: 'lecture.pdf',
            fileType: 'pdf',
          ),
        ]);

        final first = await fixture.cachedAssets.getAsset(
          'notification:course-a:asset-1',
        );
        final second = await fixture.cachedAssets.getAsset(
          'notification:course-a:asset-2',
        );
        expect(first, isNotNull);
        expect(second, isNotNull);
        expect(first!.localPath, isNot(second!.localPath));
        expect(await File(first.localPath).readAsString(), 'first payload');
        expect(await File(second.localPath).readAsString(), 'second payload');
        expect([
          for (final asset in [first, second])
            File(asset.localPath).uri.pathSegments.last,
        ], unorderedEquals(['lecture.pdf', 'lecture (2).pdf']));
      },
    );

    test(
      'advances identical versions and retains different same-size versions',
      () async {
        final fixture = await _DownloadFixture.create();
        addTearDown(fixture.dispose);
        Future<FileDetailItem> setRemote(String timestamp, String route) async {
          await fixture.database.upsertFile(
            CourseFilesCompanion.insert(
              id: 'course-file',
              courseId: 'course-a',
              fileId: 'remote-file',
              title: 'lecture.pdf',
              uploadTime: timestamp,
              downloadUrl: 'https://example.test/$route',
              previewUrl: '',
            ),
          );
          final file = (await fixture.database.getFileById('course-file'))!;
          return FileDetailItem.fromCourseFile(file, courseName: '高等数学');
        }

        final first = await setRemote('2026-11-21 15:00:00', 'first');
        await fixture.notifier.downloadFile(
          fileId: first.cacheKey,
          courseId: first.courseId,
          downloadUrl: first.downloadUrl,
          fileName: first.title,
          fileType: 'pdf',
        );
        final initial = fixture.notifier.getFileState(first.cacheKey);
        final local = File(initial.localPath!);
        final modified = await local.lastModified();
        final legacy = File('${local.parent.path}/lecture.legacy.pdf');
        expect(initial.localVersionTime, first.uploadTime);

        final identical = await setRemote('2026-11-22 15:00:00', 'first');
        expect(identical.localVersionTime, first.uploadTime);
        expect(
          await fixture.notifier.updateCourseFile(identical),
          FileUpdateResult.unchanged,
        );
        expect(await local.lastModified(), modified);
        expect(await legacy.exists(), isFalse);
        expect(
          (await fixture.database.getFileById(
            first.cacheKey,
          ))?.localVersionTime,
          identical.uploadTime,
        );
        expect(
          fixture.notifier.getFileState(first.cacheKey).contentRevision,
          initial.contentRevision,
        );

        final changed = await setRemote(
          '2026-11-23 15:00:00',
          'same-size-replacement',
        );
        expect(
          await fixture.notifier.updateCourseFile(changed),
          FileUpdateResult.replaced,
        );
        expect(await local.readAsString(), 'other payload');
        expect(await legacy.readAsString(), 'first payload');
        expect(await local.length(), await legacy.length());
        expect(
          (await fixture.database.getFileById(
            first.cacheKey,
          ))?.localVersionTime,
          changed.uploadTime,
        );
        expect(
          fixture.notifier.getFileState(first.cacheKey).contentRevision,
          isNot(initial.contentRevision),
        );

        final invalid = await setRemote('2026-11-24 15:00:00', 'empty');
        await expectLater(
          fixture.notifier.updateCourseFile(invalid),
          throwsStateError,
        );
        expect(await local.readAsString(), 'other payload');
        expect(await legacy.readAsString(), 'first payload');
        expect(
          (await fixture.database.getFileById(
            first.cacheKey,
          ))?.localVersionTime,
          changed.uploadTime,
        );
      },
    );

    test('failed replacement preserves an existing valid download', () async {
      final fixture = await _DownloadFixture.create(
        inspector: const _RejectingPayloadInspector(),
      );
      addTearDown(fixture.dispose);

      final courseDirectory = await fixture.workspace.ensureCourseDirectory(
        courseId: 'course-a',
      );
      final existingFile = File(
        '${courseDirectory.path}${Platform.pathSeparator}lecture [asset-1].pdf',
      );
      await existingFile.writeAsString('existing valid payload');
      await fixture.cachedAssets.saveDownloadedAsset(
        assetKey: 'asset-1',
        courseId: 'course-a',
        title: 'lecture.pdf',
        fileType: 'pdf',
        localPath: existingFile.path,
        fileSizeBytes: await existingFile.length(),
      );

      await fixture.notifier.downloadAsset(
        assetKey: 'asset-1',
        courseId: 'course-a',
        downloadUrl: 'https://example.test/replacement',
        fileName: 'lecture.pdf',
        fileType: 'pdf',
      );

      expect(await existingFile.readAsString(), 'existing valid payload');
      expect(
        fixture.notifier.getFileState('asset-1').status,
        DownloadStatus.downloaded,
      );
      expect(
        (await fixture.cachedAssets.getAsset('asset-1'))?.localPath,
        existingFile.path,
      );
      final stagedFiles = await courseDirectory
          .list()
          .where((entity) => entity.path.contains('.learny-download-'))
          .toList();
      expect(stagedFiles, isEmpty);
    });
  });
}

Future<File> _writeTempFile(String content) async {
  final directory = await Directory.systemTemp.createTemp('learny-download-');
  final file = File('${directory.path}/payload.bin');
  await file.writeAsString(content);
  return file;
}

class _DownloadFixture {
  _DownloadFixture({
    required this.database,
    required this.documentsDirectory,
    required this.api,
    required this.container,
    required this.workspace,
  });

  final AppDatabase database;
  final Directory documentsDirectory;
  final Learn2018Helper api;
  final ProviderContainer container;
  final FileStorageWorkspaceService workspace;

  FileDownloadNotifier get notifier =>
      container.read(fileDownloadProvider.notifier);
  CachedAssetRepository get cachedAssets =>
      container.read(cachedAssetRepositoryProvider);

  static Future<_DownloadFixture> create({
    DownloadedPayloadInspector inspector = const DownloadedPayloadInspector(),
    SessionRecoveryCoordinator? recovery,
  }) async {
    final database = AppDatabase(NativeDatabase.memory());
    final documentsDirectory = await Directory.systemTemp.createTemp(
      'learny-download-service-',
    );
    await database.upsertCourse(
      CoursesCompanion.insert(
        id: 'course-a',
        name: '高等数学',
        chineseName: '高等数学',
        courseType: 'student',
        semesterId: '2026-spring',
      ),
    );

    final api = Learn2018Helper();
    api.dio.httpClientAdapter = _DownloadAdapter();
    final workspace = FileStorageWorkspaceService(
      database: database,
      getDocumentsDirectory: () async => documentsDirectory,
    );
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(database),
        apiClientProvider.overrideWithValue(api),
        fileStorageWorkspaceServiceProvider.overrideWithValue(workspace),
        downloadedPayloadInspectorProvider.overrideWithValue(inspector),
        if (recovery != null)
          sessionRecoveryCoordinatorProvider.overrideWithValue(recovery),
      ],
    );
    return _DownloadFixture(
      database: database,
      documentsDirectory: documentsDirectory,
      api: api,
      container: container,
      workspace: workspace,
    );
  }

  Future<void> dispose() async {
    container.dispose();
    api.dio.close(force: true);
    await database.close();
    if (await documentsDirectory.exists()) {
      await documentsDirectory.delete(recursive: true);
    }
  }
}

class _DownloadAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.uri.path == '/b/attachment/session-expiry' &&
        options.uri.queryParameters['_csrf'] != 'fresh-csrf') {
      return ResponseBody.fromString(
          '<html><body>请登录</body></html>',
          200,
          headers: {
            Headers.contentTypeHeader: ['text/html'],
          },
        )
        ..redirects = [
          RedirectRecord(302, 'GET', Uri.parse('/f/redirectByStuOrTeacher')),
          RedirectRecord(302, 'GET', Uri.parse('login')),
        ];
    }
    final payload = options.path.endsWith('/first')
        ? 'first payload'
        : options.path.endsWith('/second')
        ? 'second payload'
        : options.path.endsWith('/same-size-replacement')
        ? 'other payload'
        : options.path.endsWith('/empty')
        ? ''
        : 'replacement payload';
    return ResponseBody.fromBytes(
      Uint8List.fromList(payload.codeUnits),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/pdf'],
        Headers.contentLengthHeader: ['${payload.length}'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _DownloadSessionRecovery implements SessionRecoveryCoordinator {
  int calls = 0;

  @override
  Future<SessionRecoveryResult> recoverSession({
    required Learn2018Helper apiClient,
  }) async {
    calls++;
    apiClient.setCSRFToken('fresh-csrf');
    return const SessionRecoveryResult.success(SessionRecoveryMethod.ssoCookie);
  }
}

class _RejectingPayloadInspector extends DownloadedPayloadInspector {
  const _RejectingPayloadInspector();

  @override
  Future<DownloadedPayloadValidation> inspect({
    required File file,
    required Headers headers,
    required int? statusCode,
    String? expectedFileType,
    Uri? responseUri,
  }) async {
    return const DownloadedPayloadValidation.invalid(
      errorMessage: 'invalid replacement',
    );
  }
}
