// File detail screen — preview + info panel for a course file or attachment.
//
// Opening a file uses the available local copy or downloads a missing one.
// Updates are triggered separately.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_orientation.dart';
import '../../core/design/app_toast.dart';
import '../../core/design/app_theme_colors.dart';
import '../../core/design/app_surfaces.dart';
import '../../core/design/app_materials.dart';
import '../../core/design/colors.dart';
import '../../core/design/file_type_utils.dart';
import '../../core/design/study_menu_anchor.dart';
import '../../core/files/file_asset_actions.dart';
import '../../core/files/file_asset_runtime.dart';
import '../../core/files/file_models.dart';
import '../../core/files/file_preview_registry.dart';
import '../../core/services/file_download_service.dart';
import '../../core/services/file_manager_reveal_service.dart';
import 'providers/file_bookmark_providers.dart';
import 'providers/file_queries.dart';
import 'widgets/file_preview_view.dart';
import 'widgets/file_type_mark.dart';
import 'widgets/file_update_feedback.dart';

class FileDetailScreen extends ConsumerStatefulWidget {
  const FileDetailScreen({super.key, required this.routeData});

  final FileDetailRouteData routeData;

  @override
  ConsumerState<FileDetailScreen> createState() => _FileDetailScreenState();
}

class _FileDetailScreenState extends ConsumerState<FileDetailScreen> {
  bool _showInfo = false;
  bool _updatingRead = false;
  bool _updatingFavorite = false;
  String? _downloadRequestError;

  @override
  void initState() {
    super.initState();
    Future.microtask(_startInitialDownload);
  }

  Future<void> _startInitialDownload() async {
    try {
      final file = await ref.read(
        fileDetailItemProvider(widget.routeData).future,
      );
      if (!mounted || file == null) return;
      await ref.read(fileAssetActionsProvider).ensureAvailable(file);
    } catch (_) {
      if (mounted) setState(() => _downloadRequestError = '文件下载无法启动');
    }
  }

  Future<void> _startDownload(FileDetailItem file) async {
    setState(() => _downloadRequestError = null);
    try {
      await ref.read(fileAssetActionsProvider).download(file);
    } catch (_) {
      if (mounted) setState(() => _downloadRequestError = '文件下载无法启动');
    }
  }

  Future<void> _updateFile(FileDetailItem file) {
    return ref.read(fileUpdateWithFeedbackProvider)(context, file);
  }

  Future<void> _changeReadState(
    FileDetailItem file, {
    bool? isRead,
    bool announce = true,
  }) async {
    if (_updatingRead) return;
    setState(() => _updatingRead = true);
    final target = isRead ?? file.isNew;
    try {
      await ref
          .read(fileAssetActionsProvider)
          .setReadState(file, isRead: target);
      if (mounted && announce) {
        AppToast.showSuccess(context, message: target ? '已标为已读' : '已标为未读');
      }
    } catch (_) {
      if (mounted) AppToast.showError(context, message: '文件已读状态更新失败');
    } finally {
      if (mounted) setState(() => _updatingRead = false);
    }
  }

  Future<void> _changeFavorite(FileDetailItem file, bool isFavorite) async {
    if (_updatingFavorite) return;
    setState(() => _updatingFavorite = true);
    try {
      await ref
          .read(fileFavoriteActionsProvider)
          .setFavorite(item: file, isFavorite: !isFavorite);
      if (mounted) {
        AppToast.showSuccess(context, message: isFavorite ? '已取消收藏' : '已加入收藏');
      }
    } catch (_) {
      if (mounted) AppToast.showError(context, message: '收藏状态更新失败');
    } finally {
      if (mounted) setState(() => _updatingFavorite = false);
    }
  }

  FilePreviewDescriptor _previewOf(FileDetailItem file) {
    return ref.read(filePreviewRegistryProvider).describeItem(file);
  }

  bool _canPreview(FileDetailItem file) => _previewOf(file).canInlinePreview;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final fileAsync = ref.watch(fileDetailItemProvider(widget.routeData));
    final trackedDownloadStates = ref.watch(fileDownloadProvider);
    final file = fileAsync.valueOrNull;
    final runtimeResolver = ref.read(fileAssetRuntimeResolverProvider);
    final fileState = file == null
        ? null
        : runtimeResolver.resolveDetailItem(file, trackedDownloadStates);
    final isFavorite = file == null
        ? false
        : (ref.watch(fileBookmarkStateProvider(file.cacheKey)).valueOrNull ??
              false);

    if (file != null &&
        file.supportsReadState &&
        file.persistedFileId != null) {
      ref.listen<Map<String, FileDownloadState>>(fileDownloadProvider, (
        previous,
        next,
      ) {
        final prior = previous?[file.cacheKey];
        final current = next[file.cacheKey];
        if (prior?.status != DownloadStatus.downloaded &&
            prior?.isUpdating != true &&
            current?.status == DownloadStatus.downloaded &&
            current?.errorMessage == null &&
            file.isNew) {
          _changeReadState(file, isRead: true, announce: false);
        }
      });
    }

    return PreviewOrientationScope(
      child: Scaffold(
        backgroundColor: c.bg,
        appBar: AppBar(
          toolbarHeight:
              (MediaQuery.textScalerOf(context).scale(16) * 1.4 +
                      MediaQuery.textScalerOf(context).scale(12) * 1.4 +
                      16)
                  .clamp(68.0, double.infinity),
          title: Tooltip(
            message: file?.title ?? '文件',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  file?.title ?? '文件',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (widget.routeData.courseName.isNotEmpty)
                  Text(
                    widget.routeData.courseName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: c.subtitle),
                  ),
              ],
            ),
          ),
          actions: file == null || fileState == null
              ? const []
              : _buildActions(file, fileState, isFavorite),
        ),
        body: fileAsync.when(
          loading: () =>
              const Center(child: CircularProgressIndicator.adaptive()),
          error: (error, _) => _ErrorView(
            message: '文件加载失败',
            onRetry: () =>
                ref.invalidate(fileDetailItemProvider(widget.routeData)),
          ),
          data: (file) {
            if (file == null) {
              return _ErrorView(message: '文件不存在', onRetry: null);
            }
            final resolvedState = runtimeResolver.resolveDetailItem(
              file,
              trackedDownloadStates,
            );

            return _buildBody(file, resolvedState);
          },
        ),
      ),
    );
  }

  List<Widget> _buildActions(
    FileDetailItem file,
    FileAssetRuntime fs,
    bool isFavorite,
  ) {
    final isReady = fs.isDownloaded;
    final wide = MediaQuery.sizeOf(context).width >= 840;
    final showingInfo = _showInfo || !_canPreview(file);
    final menuItems = <StudyMenuItem<_FileAction>>[
      if (!fs.hasUpdate && !fs.isDownloading)
        const StudyMenuItem(
          value: _FileAction.redownload,
          label: '重新下载',
          icon: Icons.download_rounded,
        ),
      if (isReady && !wide && !showingInfo) ...[
        const StudyMenuItem(
          value: _FileAction.share,
          label: '分享',
          icon: Icons.ios_share_rounded,
        ),
        const StudyMenuItem(
          value: _FileAction.openExternal,
          label: '外部打开',
          icon: Icons.open_in_new_rounded,
        ),
      ],
      if (isReady && !wide && supportsRevealInFileManager)
        const StudyMenuItem(
          value: _FileAction.openContainingFolder,
          label: '在文件夹中打开',
          icon: Icons.folder_open_rounded,
        ),
      if (!wide && _canPreview(file) && isReady)
        StudyMenuItem(
          value: _FileAction.toggleInfo,
          label: _showInfo ? '返回预览' : '查看信息',
          icon: _showInfo ? Icons.preview_outlined : Icons.info_outline_rounded,
        ),
    ];
    return [
      if (wide) ...[
        IconButton(
          tooltip: '外部打开',
          icon: const Icon(Icons.open_in_new_rounded),
          onPressed: isReady ? () => _openExternal(file) : null,
        ),
        if (supportsRevealInFileManager)
          IconButton(
            tooltip: '在文件夹中打开',
            icon: const Icon(Icons.folder_open_rounded),
            onPressed: isReady ? () => _openContainingFolder(file) : null,
          ),
        IconButton(
          tooltip: '分享',
          icon: const Icon(Icons.ios_share_rounded),
          onPressed: isReady ? () => _shareFile(file) : null,
        ),
        if (_canPreview(file))
          IconButton(
            tooltip: _showInfo ? '返回预览' : '文件信息',
            isSelected: _showInfo,
            icon: const Icon(Icons.info_outline_rounded),
            selectedIcon: const Icon(Icons.info_rounded),
            onPressed: isReady
                ? () => setState(() => _showInfo = !_showInfo)
                : null,
          ),
      ],
      if (file.supportsReadState && file.persistedFileId != null)
        IconButton(
          icon: Icon(
            file.isNew
                ? Icons.mark_email_unread_rounded
                : Icons.mark_email_read_outlined,
            size: 22,
          ),
          tooltip: file.isNew ? '标为已读' : '标为未读',
          onPressed: _updatingRead ? null : () => _changeReadState(file),
        ),
      IconButton(
        icon: Icon(
          isFavorite ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
          size: 22,
          color: isFavorite ? AppColors.warning : null,
        ),
        tooltip: isFavorite ? '取消收藏' : '收藏文件',
        onPressed: !isReady || _updatingFavorite
            ? null
            : () => _changeFavorite(file, isFavorite),
      ),
      if (menuItems.isNotEmpty)
        StudyMenuButton<_FileAction>(
          tooltip: '更多文件操作',
          items: menuItems,
          onSelected: (action) async {
            switch (action) {
              case _FileAction.redownload:
                if (file.persistedFileId != null && isReady) {
                  await _updateFile(file);
                } else {
                  await _startDownload(file);
                }
                break;
              case _FileAction.share:
                await _shareFile(file);
                break;
              case _FileAction.openExternal:
                await _openExternal(file);
                break;
              case _FileAction.openContainingFolder:
                await _openContainingFolder(file);
                break;
              case _FileAction.toggleInfo:
                setState(() => _showInfo = !_showInfo);
                break;
            }
          },
        ),
    ];
  }

  Widget _buildBody(FileDetailItem file, FileAssetRuntime fs) {
    switch (fs.status) {
      case DownloadStatus.downloading:
        // A path (or 100% transfer progress) does not mean publication has
        // finished. Mount a fresh reader only after the downloaded transition,
        // including replacement downloads at the same path.
        return _DownloadingView(
          progress: fs.progress,
          isUpdating: fs.isUpdating,
        );
      case DownloadStatus.none:
        if (_downloadRequestError != null) {
          return _ErrorView(
            message: _downloadRequestError!,
            onRetry: () => _startDownload(file),
          );
        }
        return _DownloadingView(progress: fs.progress);
      case DownloadStatus.failed:
        return _ErrorView(
          message: fs.errorMessage ?? '下载失败',
          onRetry: () => _startDownload(file),
        );
      case DownloadStatus.downloaded:
        final path = fs.localPath;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (fs.hasUpdate)
              _FileUpdateNotice(onUpdate: () => _updateFile(file)),
            Expanded(
              child: !_showInfo && _canPreview(file) && path != null
                  ? FilePreviewView(
                      key: ValueKey((file.cacheKey, fs.contentRevision)),
                      item: file,
                      localPath: path,
                      contentRevision: fs.contentRevision,
                      onOpenExternal: () => _openExternal(file),
                    )
                  : _FileInfoPanel(
                      file: file,
                      courseName: widget.routeData.courseName,
                      isDownloaded: MediaQuery.sizeOf(context).width < 840,
                      onOpen: () => _openExternal(file),
                      onShare: () => _shareFile(file),
                    ),
            ),
          ],
        );
    }
  }

  Future<void> _shareFile(FileDetailItem file) async {
    try {
      await ref.read(fileAssetActionsProvider).share(file);
    } catch (_) {
      if (mounted) {
        AppToast.showError(context, message: '分享失败');
      }
    }
  }

  Future<void> _openExternal(FileDetailItem file) async {
    final opened = await ref.read(fileAssetActionsProvider).open(file);
    if (!opened && mounted) {
      AppToast.showWarning(context, message: '无法打开文件');
    }
  }

  Future<void> _openContainingFolder(FileDetailItem file) async {
    final opened = await ref
        .read(fileAssetActionsProvider)
        .openContainingFolder(file);
    if (!opened && mounted) {
      AppToast.showWarning(context, message: '无法打开所在文件夹');
    }
  }
}

enum _FileAction {
  redownload,
  share,
  openExternal,
  openContainingFolder,
  toggleInfo,
}

class _FileUpdateNotice extends StatelessWidget {
  const _FileUpdateNotice({required this.onUpdate});

  final VoidCallback onUpdate;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(bottom: BorderSide(color: c.border)),
      ),
      child: SafeArea(
        top: false,
        bottom: false,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: pageGutter(context, maxWidth: 720),
            vertical: 6,
          ),
          child: OverflowBar(
            spacing: 16,
            alignment: MainAxisAlignment.spaceBetween,
            overflowSpacing: 3,
            children: [
              Text(
                '网络学堂上的文件有更新',
                style: TextStyle(color: c.text, fontSize: 14),
              ),
              FilledButton.tonal(onPressed: onUpdate, child: const Text('更新')),
            ],
          ),
        ),
      ),
    );
  }
}

class _DownloadingView extends StatelessWidget {
  const _DownloadingView({required this.progress, this.isUpdating = false});

  final double progress;
  final bool isUpdating;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final progressLabel = switch (progress) {
      >= 1 when isUpdating => '正在核对文件',
      > 0 => '${(progress * 100).toInt()}%',
      _ => '等待文件响应',
    };

    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 32,
            height: 32,
            child: CircularProgressIndicator.adaptive(
              value: progress > 0 ? progress : null,
              strokeWidth: 3,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            isUpdating ? '正在更新...' : '正在下载...',
            style: TextStyle(color: c.text, fontSize: 15),
          ),
          const SizedBox(height: 4),
          Text(
            progressLabel,
            style: TextStyle(
              color: c.subtitle,
              fontSize: 13,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.message, this.onRetry});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return AppEmptyState(
      icon: Icons.error_outline_rounded,
      title: message,
      action: onRetry == null
          ? null
          : FilledButton.tonalIcon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('重试'),
            ),
    );
  }
}

class _FileInfoPanel extends StatelessWidget {
  const _FileInfoPanel({
    required this.file,
    required this.courseName,
    required this.isDownloaded,
    this.onOpen,
    this.onShare,
  });

  final FileDetailItem file;
  final String courseName;
  final bool isDownloaded;
  final VoidCallback? onOpen;
  final VoidCallback? onShare;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final ext = FileTypeUtils.extractExt(file.title, file.fileType);

    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              pageGutter(context, maxWidth: 720),
              24,
              pageGutter(context, maxWidth: 720),
              32,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FileTypeMark(extension: ext, width: 58),
                    const SizedBox(width: 20),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            file.title,
                            style: TextStyle(
                              fontSize: 21,
                              fontWeight: FontWeight.w500,
                              color: c.text,
                              height: 1.4,
                            ),
                          ),
                          if (courseName.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Text(
                              courseName,
                              style: TextStyle(
                                fontSize: 13,
                                color: StudyPalette.of(
                                  context,
                                  StudyPalette.course(context, file.courseId),
                                ).accent,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                StudySurface(
                  radius: 16,
                  child: Column(
                    children: [
                      _MetaRow(
                        label: '类型',
                        value: ext.toUpperCase(),
                        textColor: c.text,
                        sub: c.subtitle,
                      ),
                      Divider(height: 1, color: c.border),
                      _MetaRow(
                        label: '大小',
                        value: file.size.isNotEmpty
                            ? file.size
                            : '${file.rawSize} B',
                        textColor: c.text,
                        sub: c.subtitle,
                      ),
                      Divider(height: 1, color: c.border),
                      _MetaRow(
                        label: '上传时间',
                        value: _formatUploadTime(file.uploadTime),
                        textColor: c.text,
                        sub: c.subtitle,
                      ),
                      if (file.markedImportant) ...[
                        Divider(height: 1, color: c.border),
                        _MetaRow(
                          label: '标记',
                          value: '重要文件',
                          textColor: c.text,
                          sub: c.subtitle,
                          valueColor: AppColors.warning,
                        ),
                      ],
                    ],
                  ),
                ),
                if (file.description.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '文件说明',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: c.subtitle,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          file.description,
                          style: TextStyle(
                            fontSize: 14,
                            color: c.text,
                            height: 1.6,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (isDownloaded)
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: pageGutter(context, maxWidth: 720),
              vertical: 12,
            ),
            child: SafeArea(
              top: false,
              child: Wrap(
                spacing: 12,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: onOpen,
                    icon: const Icon(Icons.open_in_new_rounded, size: 18),
                    label: const Text('外部打开'),
                  ),
                  OutlinedButton.icon(
                    onPressed: onShare,
                    icon: const Icon(Icons.ios_share_rounded, size: 18),
                    label: const Text('分享'),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  String _formatUploadTime(String raw) {
    if (raw.isEmpty) {
      return '未知';
    }
    try {
      final dt = DateTime.parse(raw);
      return '${dt.year}年${dt.month}月${dt.day}日 '
          '${dt.hour.toString().padLeft(2, '0')}:'
          '${dt.minute.toString().padLeft(2, '0')}';
    } catch (_) {
      return raw;
    }
  }
}

class _MetaRow extends StatelessWidget {
  const _MetaRow({
    required this.label,
    required this.value,
    required this.textColor,
    required this.sub,
    this.valueColor,
  });

  final String label;
  final String value;
  final Color textColor;
  final Color sub;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          SizedBox(
            width: 96,
            child: Text(label, style: TextStyle(fontSize: 14, color: sub)),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: valueColor ?? textColor,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
