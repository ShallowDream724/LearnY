import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/design/app_toast.dart';
import '../../../core/files/file_asset_actions.dart';
import '../../../core/files/file_models.dart';
import '../../../core/services/file_download_service.dart'
    show FileUpdateResult;

final fileUpdateWithFeedbackProvider =
    Provider<Future<void> Function(BuildContext, FileDetailItem)>((ref) {
      final actions = ref.watch(fileAssetActionsProvider);
      final updating = <String>{};
      return (context, item) async {
        final feedback = AppToast.capture(context);
        if (!updating.add(item.cacheKey)) return;
        try {
          final result = await actions.update(item);
          switch (result) {
            case FileUpdateResult.unchanged:
              feedback.show(message: '新旧文件完全相同。');
            case FileUpdateResult.replaced:
              feedback.show(
                message: '文件已更新，与旧版不同。旧版已保留。',
                tone: AppToastTone.success,
              );
            case FileUpdateResult.downloaded:
              feedback.show(message: '文件已下载。', tone: AppToastTone.success);
          }
        } catch (_) {
          feedback.show(message: '文件更新失败，请重试。', tone: AppToastTone.error);
        } finally {
          updating.remove(item.cacheKey);
        }
      };
    });
