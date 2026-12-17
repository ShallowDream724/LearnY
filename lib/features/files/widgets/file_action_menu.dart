import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/design/app_toast.dart';
import '../../../core/design/read_action_feedback.dart';
import '../../../core/design/study_menu_anchor.dart';
import '../../../core/files/file_asset_actions.dart';
import '../../../core/files/file_models.dart';
import '../providers/file_bookmark_providers.dart';

enum FileActionMenuAction { share, openExternal, toggleFavorite, toggleRead }

Future<void> showFileActionMenu(
  BuildContext context, {
  required FileDetailItem item,
  required bool isFavorite,
  required bool isDownloading,
  Offset? anchor,
}) async {
  final feedback = AppToast.capture(context);
  final readFeedback = ReadActionFeedback.of(context);
  final container = ProviderScope.containerOf(context, listen: false);
  final assetActions = container.read(fileAssetActionsProvider);
  final favoriteActions = container.read(fileFavoriteActionsProvider);

  final action = await showStudyMenu<FileActionMenuAction>(
    context: context,
    anchor: anchor == null ? null : anchor & Size.zero,
    title: item.title,
    subtitle: item.courseName.isNotEmpty ? item.courseName : null,
    items: [
      StudyMenuItem(
        value: FileActionMenuAction.share,
        icon: Icons.ios_share_rounded,
        label: isDownloading ? '下载完成后可分享' : '分享',
        enabled: !isDownloading,
      ),
      StudyMenuItem(
        value: FileActionMenuAction.openExternal,
        icon: Icons.open_in_new_rounded,
        label: isDownloading ? '下载完成后可打开' : '外部打开',
        enabled: !isDownloading,
      ),
      StudyMenuItem(
        value: FileActionMenuAction.toggleFavorite,
        icon: isFavorite
            ? Icons.bookmark_remove_rounded
            : Icons.bookmark_add_outlined,
        label: isFavorite ? '取消收藏' : '收藏',
        dividerBefore: true,
      ),
      if (item.supportsReadState && item.persistedFileId != null)
        StudyMenuItem(
          value: FileActionMenuAction.toggleRead,
          icon: item.isNew
              ? Icons.mark_email_read_outlined
              : Icons.mark_email_unread_outlined,
          label: item.isNew ? '标为已读' : '标为未读',
        ),
    ],
  );
  if (action == null || !context.mounted) return;

  try {
    switch (action) {
      case FileActionMenuAction.share:
        await assetActions.share(item);
        break;
      case FileActionMenuAction.openExternal:
        final opened = await assetActions.ensureAvailableAndOpen(item);
        if (!opened) {
          feedback.show(message: '无法打开文件', tone: AppToastTone.error);
        }
        break;
      case FileActionMenuAction.toggleFavorite:
        await favoriteActions.setFavorite(item: item, isFavorite: !isFavorite);
        feedback.show(
          message: isFavorite ? '已取消收藏' : '已加入收藏',
          tone: AppToastTone.success,
        );
        break;
      case FileActionMenuAction.toggleRead:
        await assetActions.setReadState(item, isRead: item.isNew);
        if (readFeedback != null) {
          readFeedback.record(
            id: 'file-${item.persistedFileId}',
            wasRead: !item.isNew,
            undo: () => assetActions.setReadState(item, isRead: !item.isNew),
          );
        } else {
          feedback.show(
            message: item.isNew ? '已标为已读' : '已标为未读',
            tone: AppToastTone.success,
          );
        }
        break;
    }
  } on FileAssetActionException catch (error) {
    feedback.show(message: error.message, tone: AppToastTone.error);
  } catch (_) {
    final message = switch (action) {
      FileActionMenuAction.share => '分享失败',
      FileActionMenuAction.openExternal => '无法打开文件',
      FileActionMenuAction.toggleFavorite => '收藏状态更新失败',
      FileActionMenuAction.toggleRead => '文件已读状态更新失败',
    };
    feedback.show(message: message, tone: AppToastTone.error);
  }
}
