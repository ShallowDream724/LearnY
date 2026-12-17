// File download service — handles downloading, caching, and opening files.
//
// Design decisions:
//
// 1. **Stream download with progress**: Uses Dio's stream response to report
//    download progress in real-time. The UI can show a progress bar.
//
// 2. **Persistent cache**: Downloaded files are stored in app documents dir
//    under `LearnY Files/<course>/`. The local path is persisted in the DB so we
//    know which files are already downloaded.
//
// 3. **Open with system**: Uses `open_filex` to open downloaded files with
//    the system's default handler (PDF reader, document viewer, etc.)
//
// 4. **State machine**: Each file goes through:
//    `none` → `downloading` → `downloaded` (or `failed`)
//
// 5. **Concurrent download guard**: Prevents the same file from being
//    downloaded multiple times simultaneously.
import 'dart:io';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;

import '../api/learn_api.dart';
import '../database/database.dart';
import '../files/cached_asset_repository.dart';
import '../files/file_access_resolver.dart';
import '../files/file_models.dart';
import '../files/file_preview_registry.dart';
import '../files/preview/archive_preview_service.dart';
import '../files/file_repository.dart';
import '../providers/providers.dart';
import 'file_cache_policy_service.dart';
import 'file_manager_reveal_service.dart';
import 'file_storage_workspace_service.dart';

// ---------------------------------------------------------------------------
//  Download state
// ---------------------------------------------------------------------------

class FileDownloadState {
  final String fileId;
  final DownloadStatus status;
  final double progress; // 0.0 to 1.0
  // Only a published, readable file; never the future download destination.
  final String? localPath;
  final String? errorMessage;
  final String? localVersionTime;
  final int? contentRevision;
  final bool isUpdating;

  const FileDownloadState({
    required this.fileId,
    this.status = DownloadStatus.none,
    this.progress = 0.0,
    this.localPath,
    this.errorMessage,
    this.localVersionTime,
    this.contentRevision,
    this.isUpdating = false,
  });

  FileDownloadState copyWith({
    DownloadStatus? status,
    double? progress,
    String? localPath,
    String? errorMessage,
  }) {
    return FileDownloadState(
      fileId: fileId,
      status: status ?? this.status,
      progress: progress ?? this.progress,
      localPath: localPath ?? this.localPath,
      errorMessage: errorMessage,
      localVersionTime: localVersionTime,
      contentRevision: contentRevision,
      isUpdating: isUpdating,
    );
  }
}

enum DownloadStatus { none, downloading, downloaded, failed }

enum FileUpdateResult { unchanged, replaced, downloaded }

class DownloadedPayloadValidation {
  const DownloadedPayloadValidation({
    required this.isValid,
    this.looksLikeSessionExpired = false,
    this.errorMessage,
  });

  final bool isValid;
  final bool looksLikeSessionExpired;
  final String? errorMessage;

  const DownloadedPayloadValidation.valid() : this(isValid: true);

  const DownloadedPayloadValidation.invalid({
    required String errorMessage,
    bool looksLikeSessionExpired = false,
  }) : this(
         isValid: false,
         looksLikeSessionExpired: looksLikeSessionExpired,
         errorMessage: errorMessage,
       );
}

class DownloadedPayloadInspector {
  const DownloadedPayloadInspector();

  static const _expiredSession = DownloadedPayloadValidation.invalid(
    errorMessage: '会话已过期，请重新登录',
    looksLikeSessionExpired: true,
  );

  Future<DownloadedPayloadValidation> inspect({
    required File file,
    required Headers headers,
    required int? statusCode,
    String? expectedFileType,
    Uri? responseUri,
  }) async {
    if (isLearnLoginUri(responseUri)) return _expiredSession;
    if (statusCode != 200) {
      return DownloadedPayloadValidation.invalid(
        errorMessage: '文件下载失败 ($statusCode)',
        looksLikeSessionExpired: statusCode == 401 || statusCode == 403,
      );
    }

    final size = await file.length();
    if (size <= 0) {
      return const DownloadedPayloadValidation.invalid(
        errorMessage: '文件下载失败 (empty file)',
      );
    }

    final normalizedType = (expectedFileType ?? '').toLowerCase();
    final allowHtml = normalizedType == 'html' || normalizedType == 'htm';
    final contentType =
        headers.value(Headers.contentTypeHeader)?.toLowerCase() ?? '';

    final snippet = await _readSnippet(file);
    final lowerSnippet = snippet.toLowerCase();

    if (looksLikeIdentityLoginPage(snippet) ||
        looksLikeLearnSessionExpiredPage(snippet)) {
      return _expiredSession;
    }

    if (!allowHtml &&
        (contentType.contains('text/html') || _looksLikeHtml(lowerSnippet))) {
      return const DownloadedPayloadValidation.invalid(
        errorMessage: '服务器返回了网页，未取得文件',
      );
    }

    return const DownloadedPayloadValidation.valid();
  }

  Future<String> _readSnippet(File file) async {
    final bytes = await file
        .openRead(0, 8192)
        .fold<List<int>>(<int>[], (buffer, chunk) => buffer..addAll(chunk));
    return utf8.decode(bytes, allowMalformed: true);
  }

  bool _looksLikeHtml(String snippet) {
    final trimmed = snippet.trimLeft();
    return trimmed.startsWith('<!doctype html') ||
        trimmed.startsWith('<html') ||
        trimmed.startsWith('<?xml') && trimmed.contains('<html');
  }
}

// ---------------------------------------------------------------------------
//  Download notifier — manages download states for all files
// ---------------------------------------------------------------------------

class FileDownloadNotifier
    extends StateNotifier<Map<String, FileDownloadState>> {
  static int _nextContentRevision = 0;
  static int _nextStagingFileId = 0;
  final Ref _ref;

  final Map<String, Future<FileUpdateResult?>> _activeDownloads = {};
  Future<void> _publicationTail = Future.value();

  FileDownloadNotifier(this._ref) : super({});

  /// Get the current download state for a file.
  FileDownloadState getFileState(String fileId) {
    return state[fileId] ??
        FileDownloadState(fileId: fileId, status: DownloadStatus.none);
  }

  /// Start downloading a file.
  ///
  /// Returns immediately — the download happens in the background.
  /// Listen to state changes to track progress.
  Future<void> downloadFile({
    required String fileId,
    required String courseId,
    required String downloadUrl,
    required String fileName,
    String? fileType,
  }) async {
    await downloadAsset(
      assetKey: fileId,
      courseId: courseId,
      downloadUrl: downloadUrl,
      fileName: fileName,
      fileType: fileType,
      persistedFileId: fileId,
      sourceKind: 'courseFile',
      routeDataJson: null,
    );
  }

  Future<void> downloadAsset({
    required String assetKey,
    required String courseId,
    required String downloadUrl,
    required String fileName,
    String? fileType,
    String? persistedFileId,
    String sourceKind = 'generic',
    String? routeDataJson,
    String? sourceUploadTime,
  }) async {
    await _joinDownload(
      assetKey,
      () => _downloadAsset(
        assetKey: assetKey,
        courseId: courseId,
        downloadUrl: downloadUrl,
        fileName: fileName,
        fileType: fileType,
        persistedFileId: persistedFileId,
        sourceKind: sourceKind,
        routeDataJson: routeDataJson,
        sourceUploadTime: sourceUploadTime,
      ),
    );
  }

  Future<FileUpdateResult> updateCourseFile(FileDetailItem item) async {
    final result = await _joinDownload(
      item.cacheKey,
      () => _downloadAsset(
        assetKey: item.cacheKey,
        courseId: item.courseId,
        downloadUrl: item.downloadUrl,
        fileName: item.title,
        fileType: item.fileType,
        persistedFileId: item.persistedFileId,
        sourceKind: item.sourceKind,
        routeDataJson: item.routeData.toJsonString(),
        sourceUploadTime: item.uploadTime,
        compareExisting: true,
      ),
    );
    if (result == null) {
      throw StateError(getFileState(item.cacheKey).errorMessage ?? '文件更新失败');
    }
    return result;
  }

  Future<FileUpdateResult?> _joinDownload(
    String assetKey,
    Future<FileUpdateResult?> Function() download,
  ) {
    final active = _activeDownloads[assetKey];
    if (active != null) return active;
    final request = Future.microtask(download);
    _activeDownloads[assetKey] = request;
    return request.whenComplete(() {
      if (identical(_activeDownloads[assetKey], request)) {
        _activeDownloads.remove(assetKey);
      }
    });
  }

  Future<FileUpdateResult?> _downloadAsset({
    required String assetKey,
    required String courseId,
    required String downloadUrl,
    required String fileName,
    required String? fileType,
    required String? persistedFileId,
    required String sourceKind,
    required String? routeDataJson,
    required String? sourceUploadTime,
    bool compareExisting = false,
  }) async {
    final epoch = _ref.read(dataSessionEpochProvider);
    bool isCurrentSession() =>
        mounted && _ref.read(dataSessionEpochProvider) == epoch;
    final previousState = state[assetKey];
    var previousLocalPath = previousState?.localPath;
    String? temporaryPath;
    try {
      final api = _ref.read(apiClientProvider);
      final database = _ref.read(databaseProvider);
      final fileRepository = _ref.read(fileRepositoryProvider);
      final cachedAssetRepository = _ref.read(cachedAssetRepositoryProvider);
      final accessResolver = _ref.read(fileAccessResolverProvider);
      final payloadInspector = _ref.read(downloadedPayloadInspectorProvider);
      final workspace = _ref.read(fileStorageWorkspaceServiceProvider);
      final downloadDir = await workspace.ensureCourseDirectory(
        courseId: courseId,
      );
      previousLocalPath = await _resolveExistingLocalPath(assetKey);
      final localVersionTime = persistedFileId == null
          ? null
          : sourceUploadTime ??
                (await fileRepository.getFileById(persistedFileId))?.uploadTime;
      final transfer = FileDownloadState(
        fileId: assetKey,
        status: DownloadStatus.downloading,
        localPath: previousLocalPath,
        localVersionTime: previousState?.localVersionTime,
        contentRevision: previousState?.contentRevision,
        isUpdating: compareExisting && previousLocalPath != null,
      );
      if (!isCurrentSession()) return null;
      _updateState(assetKey, transfer);

      final resolvedFileAccess = accessResolver.resolve(
        title: fileName,
        fileType: fileType,
      );
      final stagedPath = await _uniqueStagingPath(downloadDir);
      temporaryPath = stagedPath;

      await _downloadWithRecovery(
        api: api,
        transfer: transfer,
        downloadUrl: downloadUrl,
        temporaryPath: stagedPath,
        fileType: fileType,
        payloadInspector: payloadInspector,
        isCurrentSession: isCurrentSession,
      );
      final stagedFile = File(stagedPath);
      final fileSizeBytes = await stagedFile.length();
      final oldPath = previousLocalPath;
      File? oldFile = oldPath == null ? null : File(oldPath);
      if (oldFile != null && !await oldFile.exists()) oldFile = null;
      final unchanged =
          compareExisting &&
          oldFile != null &&
          await _sameFileContent(oldFile, stagedFile, fileSizeBytes);

      return await _serializePublication(() async {
        if (!isCurrentSession()) return null;

        final previousFile = oldFile != null && await oldFile.exists()
            ? oldFile
            : null;
        final keepCurrent = unchanged && previousFile != null;
        final filePath = keepCurrent
            ? previousFile.path
            : await workspace.availableFilePath(
                directory: downloadDir,
                fileName: resolvedFileAccess.storedFileName,
                ownedPath: previousFile?.path,
              );
        Future<void> persistDownload() => database.transaction(() async {
          if (!isCurrentSession()) throw StateError('账户已切换');
          await cachedAssetRepository.saveDownloadedAsset(
            assetKey: assetKey,
            courseId: courseId,
            title: fileName,
            fileType: fileType ?? resolvedFileAccess.extension,
            localPath: filePath,
            fileSizeBytes: fileSizeBytes,
            persistedFileId: persistedFileId,
            sourceKind: sourceKind,
            routeDataJson: routeDataJson,
          );
          if (persistedFileId != null) {
            await fileRepository.updateDownloadState(
              persistedFileId,
              'downloaded',
              filePath,
              localVersionTime: localVersionTime,
            );
          }
        });

        if (keepCurrent) {
          await persistDownload();
        } else {
          String? legacyPath;
          if (previousFile != null) {
            final extension = p.extension(previousFile.path);
            legacyPath = await workspace.availableFilePath(
              directory: downloadDir,
              fileName:
                  '${p.basenameWithoutExtension(filePath)}.legacy$extension',
            );
            final preview = _ref
                .read(filePreviewRegistryProvider)
                .describe(fileName: resolvedFileAccess.storedFileName);
            if (preview.capability == FilePreviewCapability.archive) {
              await _ref
                  .read(archivePreviewServiceProvider)
                  .clearExtractedContent(
                    courseId: courseId,
                    containerAssetKey: assetKey,
                  );
            }
          }
          await _publishValidatedDownload(
            stagedFile: stagedFile,
            publishedPath: filePath,
            previousFile: previousFile,
            legacyPath: legacyPath,
            persist: persistDownload,
          );
          temporaryPath = null;
        }

        if (!isCurrentSession()) return null;
        _updateState(
          assetKey,
          FileDownloadState(
            fileId: assetKey,
            status: DownloadStatus.downloaded,
            progress: 1,
            localPath: filePath,
            localVersionTime: localVersionTime,
            contentRevision: keepCurrent
                ? previousState?.contentRevision
                : ++_nextContentRevision,
          ),
        );
        await _applyCachePolicy();

        if (keepCurrent) return FileUpdateResult.unchanged;
        return previousFile == null
            ? FileUpdateResult.downloaded
            : FileUpdateResult.replaced;
      });
    } catch (error) {
      if (!isCurrentSession()) return null;
      final oldPath = previousLocalPath;
      if (oldPath != null && await File(oldPath).exists()) {
        _updateState(
          assetKey,
          FileDownloadState(
            fileId: assetKey,
            status: DownloadStatus.downloaded,
            progress: 1,
            localPath: oldPath,
            localVersionTime: previousState?.localVersionTime,
            contentRevision: previousState?.contentRevision,
            errorMessage: error.toString(),
          ),
        );
      } else {
        _updateState(
          assetKey,
          FileDownloadState(
            fileId: assetKey,
            status: DownloadStatus.failed,
            errorMessage: error.toString(),
          ),
        );
      }
      return null;
    } finally {
      final stagedPath = temporaryPath;
      if (stagedPath != null) await _deleteIfExists(stagedPath);
    }
  }

  Future<void> _applyCachePolicy() async {
    try {
      final policyResult = await _ref
          .read(fileCachePolicyServiceProvider)
          .enforceLimit(protectedAssetKeys: _activeDownloads.keys.toSet());
      final clearedKeys = {
        ...policyResult.evictedAssetKeys,
        ...policyResult.repairedAssetKeys,
      };
      if (clearedKeys.isNotEmpty) {
        clearTrackedStates(clearedKeys);
      }
    } on FileSystemException {
      // Housekeeping can be retried when the cache is next opened.
    }
  }

  Future<T> _serializePublication<T>(Future<T> Function() publish) {
    final request = _publicationTail.then((_) => publish());
    _publicationTail = request.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return request;
  }

  Future<bool> _sameFileContent(
    File current,
    File staged,
    int stagedSize,
  ) async {
    if (await current.length() != stagedSize) return false;
    final currentHash = await sha256.bind(current.openRead()).single;
    final stagedHash = await sha256.bind(staged.openRead()).single;
    return currentHash == stagedHash;
  }

  Future<Response<dynamic>> _downloadWithRecovery({
    required Learn2018Helper api,
    required FileDownloadState transfer,
    required String downloadUrl,
    required String temporaryPath,
    required String? fileType,
    required DownloadedPayloadInspector payloadInspector,
    required bool Function() isCurrentSession,
  }) async {
    final firstResponse = await _performDownload(
      api: api,
      transfer: transfer,
      downloadUrl: downloadUrl,
      temporaryPath: temporaryPath,
      isCurrentSession: isCurrentSession,
    );
    final firstValidation = await payloadInspector.inspect(
      file: File(temporaryPath),
      headers: firstResponse.headers,
      statusCode: firstResponse.statusCode,
      expectedFileType: fileType,
      responseUri: effectiveResponseUri(firstResponse),
    );
    if (firstValidation.isValid) {
      return firstResponse;
    }

    await _deleteIfExists(temporaryPath);
    if (!isCurrentSession() ||
        !firstValidation.looksLikeSessionExpired ||
        !isLearnAssetUri(Uri.parse(downloadUrl))) {
      throw StateError(firstValidation.errorMessage ?? '文件下载失败');
    }

    final recovered = await _ref
        .read(sessionRecoveryCoordinatorProvider)
        .recoverSession(apiClient: api);
    if (!recovered.recovered || !isCurrentSession()) {
      throw StateError(firstValidation.errorMessage ?? '会话已过期，请重新登录');
    }

    final retryResponse = await _performDownload(
      api: api,
      transfer: transfer,
      downloadUrl: downloadUrl,
      temporaryPath: temporaryPath,
      isCurrentSession: isCurrentSession,
    );
    final retryValidation = await payloadInspector.inspect(
      file: File(temporaryPath),
      headers: retryResponse.headers,
      statusCode: retryResponse.statusCode,
      expectedFileType: fileType,
      responseUri: effectiveResponseUri(retryResponse),
    );
    if (!retryValidation.isValid) {
      await _deleteIfExists(temporaryPath);
      throw StateError(retryValidation.errorMessage ?? '文件下载失败');
    }
    return retryResponse;
  }

  Future<Response<dynamic>> _performDownload({
    required Learn2018Helper api,
    required FileDownloadState transfer,
    required String downloadUrl,
    required String temporaryPath,
    required bool Function() isCurrentSession,
  }) {
    return api.dio.download(
      withLearnAssetCsrf(Uri.parse(downloadUrl), api.getCSRFToken()).toString(),
      temporaryPath,
      options: Options(validateStatus: (_) => true),
      onReceiveProgress: (received, total) {
        if (total > 0 && isCurrentSession()) {
          _updateState(
            transfer.fileId,
            transfer.copyWith(progress: received / total),
          );
        }
      },
    );
  }

  Future<String> _uniqueStagingPath(Directory directory) async {
    while (true) {
      final suffix =
          '${DateTime.now().microsecondsSinceEpoch}-$pid-${++_nextStagingFileId}';
      final candidate = p.join(directory.path, '.learny-download-$suffix.tmp');
      if (!await File(candidate).exists()) {
        return candidate;
      }
    }
  }

  Future<void> _publishValidatedDownload({
    required File stagedFile,
    required String publishedPath,
    required File? previousFile,
    required String? legacyPath,
    required Future<void> Function() persist,
  }) async {
    final movePrevious =
        previousFile != null &&
        p.equals(p.dirname(previousFile.path), p.dirname(publishedPath));
    File? legacyFile;
    var published = false;
    try {
      if (previousFile != null && legacyPath != null) {
        legacyFile = movePrevious
            ? await previousFile.rename(legacyPath)
            : await previousFile.copy(legacyPath);
      }
      await stagedFile.rename(publishedPath);
      published = true;
      await persist();
    } catch (_) {
      if (movePrevious && legacyFile != null) {
        await legacyFile.rename(previousFile.path);
        if (published && !p.equals(previousFile.path, publishedPath)) {
          await _deleteIfExists(publishedPath);
        }
      } else {
        if (published) await _deleteIfExists(publishedPath);
        if (legacyFile != null) await _deleteIfExists(legacyFile.path);
      }
      rethrow;
    }
  }

  Future<void> _deleteIfExists(String path) async {
    final file = File(path);
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } on FileSystemException {
      // Cleanup must not hide the download or publication result.
    }
  }

  /// Open a downloaded file with the system handler.
  Future<bool> openFile(String assetKey) async {
    final localPath = await _resolveExistingLocalPath(assetKey);
    if (localPath == null) {
      // File was deleted externally — reset state
      if (await _hasStoredLocalPath(assetKey)) {
        await _resetDownloadState(assetKey);
      }
      return false;
    }

    final file = File(localPath);
    final accessDescriptor = await _resolveAccessDescriptor(
      assetKey: assetKey,
      localPath: localPath,
    );
    final result = await OpenFilex.open(
      localPath,
      type: accessDescriptor?.mimeType,
    );
    if (result.type == ResultType.done) {
      await _touchCachedAsset(assetKey, file);
    }
    return result.type == ResultType.done;
  }

  Future<bool> openContainingFolder(String assetKey) async {
    final revealService = _ref.read(fileManagerRevealServiceProvider);
    if (!revealService.isSupported) {
      return false;
    }

    final localPath = await _resolveExistingLocalPath(assetKey);
    if (localPath == null) {
      if (await _hasStoredLocalPath(assetKey)) {
        await _resetDownloadState(assetKey);
      }
      return false;
    }

    return revealService.revealFile(localPath);
  }

  /// Delete a downloaded file and reset state.
  Future<void> deleteFile(String assetKey) async {
    final localPath = await _resolveExistingLocalPath(assetKey);
    final file = await _ref
        .read(cachedAssetRepositoryProvider)
        .getAsset(assetKey);
    final courseId = file?.courseId;
    if (localPath != null) {
      final file = File(localPath);
      if (await file.exists()) {
        await file.delete();
      }
    }

    if (courseId != null && courseId.isNotEmpty) {
      await _ref
          .read(archivePreviewServiceProvider)
          .clearExtractedContent(
            courseId: courseId,
            containerAssetKey: assetKey,
          );
    }

    await _resetDownloadState(assetKey);
  }

  /// Initialize download states from DB (for files already downloaded).
  Future<void> loadInitialStates(List<CourseFile> files) async {
    final newState = Map<String, FileDownloadState>.from(state);
    for (final f in files) {
      if (f.localDownloadState == 'downloaded' && f.localFilePath != null) {
        // Verify file still exists
        final file = File(f.localFilePath!);
        if (await file.exists()) {
          newState[f.id] = FileDownloadState(
            fileId: f.id,
            status: DownloadStatus.downloaded,
            progress: 1.0,
            localPath: f.localFilePath,
            localVersionTime: f.localVersionTime,
          );
        } else {
          // File was deleted externally — reset
          final fileRepository = _ref.read(fileRepositoryProvider);
          await fileRepository.updateDownloadState(f.id, 'none', null);
          _activeDownloads.remove(f.id);
          newState.remove(f.id);
        }
      } else {
        _activeDownloads.remove(f.id);
        newState.remove(f.id);
      }
    }
    state = newState;
  }

  /// Clear all in-memory download states (used after cache wipe).
  void clearAll() {
    _activeDownloads.clear();
    state = {};
  }

  void clearTrackedStates(Iterable<String> fileIds) {
    final nextState = Map<String, FileDownloadState>.from(state);
    for (final fileId in fileIds) {
      _activeDownloads.remove(fileId);
      nextState.remove(fileId);
    }
    state = nextState;
  }

  void _updateState(String fileId, FileDownloadState fileState) {
    state = Map.from(state)..[fileId] = fileState;
  }

  Future<String?> _resolveExistingLocalPath(String assetKey) async {
    for (final candidate in await _candidateLocalPaths(assetKey)) {
      if (await File(candidate).exists()) {
        return candidate;
      }
    }
    return null;
  }

  Future<bool> _hasStoredLocalPath(String assetKey) async {
    return (await _candidateLocalPaths(assetKey)).isNotEmpty;
  }

  Future<List<String>> _candidateLocalPaths(String assetKey) async {
    final candidates = <String>[];
    final inMemoryPath = state[assetKey]?.localPath;
    if (inMemoryPath != null && inMemoryPath.isNotEmpty) {
      candidates.add(inMemoryPath);
    }
    final cachedAsset = await _ref
        .read(cachedAssetRepositoryProvider)
        .getAsset(assetKey);
    if (cachedAsset != null && cachedAsset.localPath.isNotEmpty) {
      candidates.add(cachedAsset.localPath);
    }

    final file = await _ref.read(fileRepositoryProvider).getFileById(assetKey);
    final persistedPath = file?.localFilePath;
    if (persistedPath != null && persistedPath.isNotEmpty) {
      candidates.add(persistedPath);
    }

    final deduped = <String>[];
    final seen = <String>{};
    for (final candidate in candidates) {
      final normalized = p.normalize(candidate);
      if (seen.add(normalized)) {
        deduped.add(candidate);
      }
    }
    return deduped;
  }

  Future<void> _resetDownloadState(String assetKey) async {
    final fileRepository = _ref.read(fileRepositoryProvider);
    final cachedAssetRepository = _ref.read(cachedAssetRepositoryProvider);
    final cachedAsset = await cachedAssetRepository.getAsset(assetKey);

    final persistedFileId = cachedAsset?.persistedFileId ?? assetKey;
    final persistedFile = await fileRepository.getFileById(persistedFileId);
    if (persistedFile != null) {
      await fileRepository.updateDownloadState(persistedFile.id, 'none', null);
    }

    await cachedAssetRepository.deleteAsset(assetKey);

    _activeDownloads.remove(assetKey);
    final nextState = Map<String, FileDownloadState>.from(state);
    nextState.remove(assetKey);
    state = nextState;
  }

  Future<FileAccessDescriptor?> _resolveAccessDescriptor({
    required String assetKey,
    required String localPath,
  }) async {
    final accessResolver = _ref.read(fileAccessResolverProvider);
    final cachedAsset = await _ref
        .read(cachedAssetRepositoryProvider)
        .getAsset(assetKey);
    if (cachedAsset != null) {
      return accessResolver.resolve(
        title: cachedAsset.title,
        fileType: cachedAsset.fileType,
      );
    }

    final persistedFile = await _ref
        .read(fileRepositoryProvider)
        .getFileById(assetKey);
    if (persistedFile != null) {
      return accessResolver.resolve(
        title: persistedFile.title,
        fileType: persistedFile.fileType,
      );
    }

    final fileName = p.basename(localPath);
    if (fileName.isEmpty) {
      return null;
    }
    return accessResolver.resolve(title: fileName);
  }

  Future<void> _touchCachedAsset(String assetKey, File file) async {
    final cachedAssetRepository = _ref.read(cachedAssetRepositoryProvider);
    final accessedAt = DateTime.now().toIso8601String();
    final cachedAsset = await cachedAssetRepository.getAsset(assetKey);
    if (cachedAsset != null) {
      await cachedAssetRepository.touchAsset(assetKey, accessedAt: accessedAt);
      return;
    }

    final persistedFile = await _ref
        .read(fileRepositoryProvider)
        .getFileById(assetKey);
    if (persistedFile == null) {
      return;
    }
    final semesterId = _ref.read(currentSemesterIdProvider);
    final courseNames = await _ref
        .read(fileRepositoryProvider)
        .getCourseNameMap(semesterId);

    await cachedAssetRepository.saveDownloadedAsset(
      assetKey: assetKey,
      courseId: persistedFile.courseId,
      title: persistedFile.title,
      fileType: persistedFile.fileType,
      localPath: file.path,
      fileSizeBytes: await file.length(),
      persistedFileId: persistedFile.id,
      sourceKind: 'courseFile',
      routeDataJson: FileDetailRouteData.courseFile(
        fileId: persistedFile.id,
        courseId: persistedFile.courseId,
        courseName: courseNames[persistedFile.courseId] ?? '',
      ).toJsonString(),
      accessedAt: accessedAt,
    );
  }
}

// ---------------------------------------------------------------------------
//  Provider
// ---------------------------------------------------------------------------

final fileDownloadProvider =
    StateNotifierProvider<FileDownloadNotifier, Map<String, FileDownloadState>>(
      (ref) => FileDownloadNotifier(ref),
    );

final downloadedPayloadInspectorProvider = Provider<DownloadedPayloadInspector>(
  (ref) {
    return const DownloadedPayloadInspector();
  },
);
