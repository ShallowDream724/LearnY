import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../database/database.dart' as db;
import '../services/file_download_service.dart';
import 'file_models.dart';

class FileAssetRuntime {
  const FileAssetRuntime({
    required this.assetKey,
    required this.status,
    this.progress = 0,
    this.localPath,
    this.errorMessage,
    this.hasUpdate = false,
    this.isUpdating = false,
    this.contentRevision,
  });

  final String assetKey;
  final DownloadStatus status;
  final double progress;
  final String? localPath;
  final String? errorMessage;
  final bool hasUpdate;
  final bool isUpdating;
  final int? contentRevision;

  bool get isDownloaded => status == DownloadStatus.downloaded;
  bool get isDownloading => status == DownloadStatus.downloading;
  bool get hasFailure => status == DownloadStatus.failed;
}

class FileAssetRuntimeResolver {
  const FileAssetRuntimeResolver();

  FileAssetRuntime resolveCourseFile(
    db.CourseFile file,
    Map<String, FileDownloadState> trackedStates,
  ) {
    return _resolve(
      assetKey: file.id,
      trackedState: trackedStates[file.id],
      persistedDownloaded: file.localDownloadState == 'downloaded',
      persistedLocalPath: file.localFilePath,
      persistedLocalVersionTime: file.localVersionTime,
      remoteVersionTime: file.uploadTime,
    );
  }

  FileAssetRuntime resolveDetailItem(
    FileDetailItem item,
    Map<String, FileDownloadState> trackedStates,
  ) {
    return _resolve(
      assetKey: item.cacheKey,
      trackedState: trackedStates[item.cacheKey],
      persistedDownloaded: item.localDownloadState == 'downloaded',
      persistedLocalPath: item.localFilePath,
      persistedLocalVersionTime: item.localVersionTime,
      remoteVersionTime: item.sourceKind == 'courseFile'
          ? item.uploadTime
          : null,
    );
  }

  FileAssetRuntime resolveAttachment({
    required String assetKey,
    required db.CachedAsset? cachedAsset,
    required Map<String, FileDownloadState> trackedStates,
  }) {
    return _resolve(
      assetKey: assetKey,
      trackedState: trackedStates[assetKey],
      persistedDownloaded: cachedAsset != null,
      persistedLocalPath: cachedAsset?.localPath,
    );
  }

  FileAssetRuntime _resolve({
    required String assetKey,
    required FileDownloadState? trackedState,
    required bool persistedDownloaded,
    required String? persistedLocalPath,
    String? persistedLocalVersionTime,
    String? remoteVersionTime,
  }) {
    final persistedPath = persistedDownloaded ? persistedLocalPath : null;
    if (trackedState?.status == DownloadStatus.downloading ||
        trackedState?.status == DownloadStatus.failed) {
      final isUpdating = trackedState!.isUpdating;
      final localPath =
          trackedState.localPath ?? (isUpdating ? persistedPath : null);
      return FileAssetRuntime(
        assetKey: assetKey,
        status: trackedState.status,
        progress: trackedState.progress,
        localPath: localPath,
        errorMessage: trackedState.errorMessage,
        hasUpdate:
            isUpdating &&
            localPath != null &&
            _isNewerVersion(
              remoteVersionTime,
              trackedState.localVersionTime ?? persistedLocalVersionTime,
            ),
        isUpdating: isUpdating,
        contentRevision: trackedState.contentRevision,
      );
    }

    final trackedDownload = trackedState?.status == DownloadStatus.downloaded
        ? trackedState
        : null;
    final trackedVersionTime = trackedDownload?.localVersionTime;
    // A completed download can arrive before the database stream. Once the
    // versions agree, the persisted path also reflects any storage moves.
    final preferredPath =
        trackedVersionTime != null &&
            trackedVersionTime != persistedLocalVersionTime
        ? trackedDownload?.localPath ?? persistedPath
        : persistedPath ?? trackedDownload?.localPath;

    if (preferredPath != null) {
      return FileAssetRuntime(
        assetKey: assetKey,
        status: DownloadStatus.downloaded,
        progress: 1,
        localPath: preferredPath,
        errorMessage: trackedDownload?.errorMessage,
        hasUpdate: _isNewerVersion(
          remoteVersionTime,
          trackedVersionTime ?? persistedLocalVersionTime,
        ),
        contentRevision: trackedDownload?.contentRevision,
      );
    }

    return FileAssetRuntime(assetKey: assetKey, status: DownloadStatus.none);
  }

  bool _isNewerVersion(String? remoteVersionTime, String? localVersionTime) {
    if (remoteVersionTime == null || localVersionTime == null) return false;
    final remoteTime = DateTime.tryParse(remoteVersionTime.trim());
    final localTime = DateTime.tryParse(localVersionTime.trim());
    return remoteTime != null &&
        localTime != null &&
        remoteTime.isAfter(localTime);
  }
}

final fileAssetRuntimeResolverProvider = Provider<FileAssetRuntimeResolver>((
  ref,
) {
  return const FileAssetRuntimeResolver();
});
