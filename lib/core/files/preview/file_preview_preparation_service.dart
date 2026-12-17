import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../file_models.dart';
import '../file_preview_registry.dart';
import 'archive_preview_service.dart';
import 'archive_source.dart';
import 'file_preview_models.dart';

class FilePreviewPreparationService {
  const FilePreviewPreparationService({
    required FilePreviewRegistry registry,
    required ArchivePreviewService archiveService,
    this.maxTextCharacters = 100000,
  }) : _registry = registry,
       _archiveService = archiveService;

  final FilePreviewRegistry _registry;
  final ArchivePreviewService _archiveService;
  final int maxTextCharacters;

  Future<PreparedFilePreview> prepare({
    required FileDetailItem item,
    required String localPath,
  }) async {
    final descriptor = _registry.describeItem(item);

    try {
      switch (descriptor.capability) {
        case FilePreviewCapability.pdf:
          return PdfPreparedFilePreview(
            descriptor: descriptor,
            filePath: localPath,
          );
        case FilePreviewCapability.image:
          return ImagePreparedFilePreview(
            descriptor: descriptor,
            filePath: localPath,
          );
        case FilePreviewCapability.text:
          return await _prepareTextPreview(
            descriptor: descriptor,
            localPath: localPath,
          );
        case FilePreviewCapability.document:
          return UnsupportedPreparedFilePreview(
            descriptor: descriptor,
            message: 'Word 文档暂不支持内置预览，请使用外部应用打开。',
          );
        case FilePreviewCapability.spreadsheet:
          return UnsupportedPreparedFilePreview(
            descriptor: descriptor,
            message: '表格文档暂不支持内置预览，请使用外部应用打开。',
          );
        case FilePreviewCapability.presentation:
          return UnsupportedPreparedFilePreview(
            descriptor: descriptor,
            message: '演示文稿暂不支持内置预览，请使用外部应用打开。',
          );
        case FilePreviewCapability.archive:
          return await _archiveService.inspect(
            descriptor: descriptor,
            localPath: localPath,
          );
        case FilePreviewCapability.none:
          return UnsupportedPreparedFilePreview(
            descriptor: descriptor,
            message: '当前文件暂不支持内置预览。',
          );
      }
    } on ArchivePreviewException catch (error) {
      return UnsupportedPreparedFilePreview(
        descriptor: descriptor,
        message: error.message,
      );
    } catch (_) {
      return UnsupportedPreparedFilePreview(
        descriptor: descriptor,
        message: '文件已下载，但内置预览准备失败。',
      );
    }
  }

  Future<TextPreparedFilePreview> _prepareTextPreview({
    required FilePreviewDescriptor descriptor,
    required String localPath,
  }) async {
    // Text entries can be as large as the entire archive. Cancel the read as
    // soon as the preview is full, including for extracted files.
    final buffer = StringBuffer();
    var isTruncated = false;
    await for (final chunk in File(
      localPath,
    ).openRead().transform(utf8.decoder)) {
      var remaining = maxTextCharacters - buffer.length;
      if (chunk.length <= remaining) {
        buffer.write(chunk);
        continue;
      }
      if (remaining > 0 &&
          (chunk.codeUnitAt(remaining - 1) & 0xfc00) == 0xd800) {
        remaining--;
      }
      buffer.write(chunk.substring(0, remaining));
      buffer.write('\n\n…（仅显示部分内容）');
      isTruncated = true;
      break;
    }

    return TextPreparedFilePreview(
      descriptor: descriptor,
      content: buffer.toString(),
      isTruncated: isTruncated,
    );
  }
}

final filePreviewPreparationServiceProvider =
    Provider<FilePreviewPreparationService>((ref) {
      return FilePreviewPreparationService(
        registry: ref.watch(filePreviewRegistryProvider),
        archiveService: ref.watch(archivePreviewServiceProvider),
      );
    });
