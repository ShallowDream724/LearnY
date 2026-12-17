part of 'archive_preview_service.dart';

const _archiveStagingPrefix = '.archive-pending-';

// Standalone entry points keep service closures (including storage/plugin
// callbacks) out of the object graph copied into a new isolate.
Future<ArchivePreviewDocument> _inspectArchiveInWorker(
  _ArchivePreviewWorker worker,
  String path,
  ArchiveNameDecodingMode mode,
  FilePreviewRegistry registry,
) => Isolate.run(() => worker.inspect(path, mode, registry));

Future<String> _materializeArchiveInWorker(
  _ArchivePreviewWorker worker,
  String source,
  String cache,
  String path,
  int? index,
  int size,
) => Isolate.run(() => worker.materialize(source, cache, path, index, size));

Future<ArchiveExtractionResult> _extractArchiveInWorker(
  _ArchivePreviewWorker worker,
  String source,
  String cache,
  ArchiveNameDecodingMode mode,
) => Isolate.run(() => worker.extractAll(source, cache, mode));

Future<bool> _canReuseEntry(String path, int size, String source) async {
  final stat = await FileStat.stat(path);
  if (stat.type != FileSystemEntityType.file ||
      stat.size != size ||
      await FileSystemEntity.isLink(path)) {
    return false;
  }
  final archive = await FileStat.stat(source);
  return archive.type == FileSystemEntityType.file &&
      !archive.modified.isAfter(stat.modified);
}

String _archiveOutputPath(String root, String entryPath) {
  final parts = entryPath
      .split('/')
      .map(ArchivePreviewService._sanitizePathSegment);
  final path = p.normalize(p.joinAll([root, ...parts]));
  if (!p.isWithin(root, path)) throw const FormatException('压缩包路径无效');
  return path;
}

// Only paths, limits and lightweight metadata cross the isolate boundary.
// Format-specific streams and native handles stay in the worker.
class _ArchivePreviewWorker {
  const _ArchivePreviewWorker({
    required this.nameDecoder,
    required this.maxEntries,
    required this.maxBytes,
  });

  final ArchiveEntryNameDecoder nameDecoder;
  final int maxEntries;
  final int maxBytes;

  Future<ArchiveSource> _open(String path, ArchiveNameDecodingMode mode) async {
    final ext = p.extension(path).toLowerCase();
    if (ext == '.rar' || (ext != '.zip' && _hasRarSignature(path))) {
      return RarArchiveSource.open(path, maxEntries: maxEntries);
    }
    return ZipArchiveSource.open(
      path,
      mode: mode,
      nameDecoder: nameDecoder,
      maxEntries: maxEntries,
    );
  }

  bool _hasRarSignature(String path) {
    final file = File(path).openSync();
    try {
      return String.fromCharCodes(file.readSync(6)) == 'Rar!\x1a\x07';
    } finally {
      file.closeSync();
    }
  }

  Future<ArchivePreviewDocument> inspect(
    String path,
    ArchiveNameDecodingMode mode,
    FilePreviewRegistry registry,
  ) async {
    final source = await _open(path, mode);
    try {
      return ArchivePreviewService._buildDocument(
        registry: registry,
        maxEntries: maxEntries,
        totalUncompressedBytes: _validateSize(source),
        compressedSizeBytes: await File(path).length(),
        nameDecodingMode: mode,
        context: _ArchiveInspection(
          decodedFiles: _index(source),
          canCompatibilityOpen: source.canCompatibilityOpen,
        ),
      );
    } finally {
      await source.close();
    }
  }

  List<_ArchiveEntryMetadata> _index(ArchiveSource source) {
    final usedPaths = <String>{};
    final results = <_ArchiveEntryMetadata>[];
    for (final (index, member) in source.members.indexed) {
      final raw = ArchivePreviewService._normalizeArchivePath(member.path);
      final parts = raw.split('/');
      if (raw.length > 4096 || parts.length > 64) {
        throw const ArchivePreviewException('压缩包内路径过长，请用外部应用打开');
      }
      final normalized = raw.isEmpty
          ? ''
          : parts.map(ArchivePreviewService._sanitizePathSegment).join('/');
      final path = ArchivePreviewService._ensureUniqueArchivePath(
        normalized.isEmpty ? 'entry_$index' : normalized,
        usedPaths,
      );
      usedPaths.add(path.toLowerCase());
      results.add(
        _ArchiveEntryMetadata(
          fileIndex: index,
          decodedPath: path,
          size: member.size,
          packedSize: member.packedSize,
        ),
      );
    }
    return results;
  }

  Future<String> materialize(
    String sourcePath,
    String cachePath,
    String entryPath,
    int? index,
    int expectedSize,
  ) async {
    final outputPath = _archiveOutputPath(cachePath, entryPath);
    final source = await _open(sourcePath, ArchiveNameDecodingMode.standard);
    try {
      _validateSize(source);
      final selected =
          index ?? _index(source).indexWhere((m) => m.decodedPath == entryPath);
      if (selected < 0 ||
          selected >= source.members.length ||
          source.members[selected].size != expectedSize) {
        throw const ArchivePreviewException('压缩包已更新，请重新打开');
      }
      await _withStagingDirectory(cachePath, (staging) async {
        await _writeFile(
          source,
          selected,
          outputPath,
          p.join(staging.path, 'entry'),
        );
      });
      return outputPath;
    } finally {
      await source.close();
    }
  }

  Future<ArchiveExtractionResult> extractAll(
    String sourcePath,
    String cachePath,
    ArchiveNameDecodingMode mode,
  ) async {
    final source = await _open(sourcePath, mode);
    try {
      final totalBytes = _validateSize(source);
      await _withStagingDirectory(cachePath, (staging) async {
        for (final file in _index(source)) {
          final outputPath = _archiveOutputPath(cachePath, file.decodedPath);
          if (await _canReuseEntry(outputPath, file.size, sourcePath)) continue;
          await _writeFile(
            source,
            file.fileIndex,
            outputPath,
            p.join(staging.path, '${file.fileIndex}'),
          );
        }
      });
      return ArchiveExtractionResult(
        fileCount: source.members.length,
        totalBytes: totalBytes,
      );
    } finally {
      await source.close();
    }
  }

  int _validateSize(ArchiveSource source) {
    var total = 0;
    for (final file in source.members) {
      if (file.size < 0 || file.size > maxBytes - total) {
        throw const FormatException('压缩包展开后体积过大，暂不支持内置浏览');
      }
      total += file.size;
    }
    return total;
  }

  Future<void> _withStagingDirectory(
    String cachePath,
    Future<void> Function(Directory staging) action,
  ) async {
    final cache = Directory(cachePath);
    await cache.parent.create(recursive: true);
    // Keep pending output beside the cache on the same volume, so a completed
    // file can be published by rename and is never listed as extracted content.
    final staging = await cache.parent.createTemp(_archiveStagingPrefix);
    try {
      await action(staging);
    } finally {
      await staging.delete(recursive: true);
    }
  }

  Future<void> _writeFile(
    ArchiveSource source,
    int index,
    String outputPath,
    String temporaryPath,
  ) async {
    final file = source.members[index];
    final output = _CheckedArchiveOutput(
      temporaryPath,
      file.size,
      file.crc32 != null,
    );
    try {
      source.writeMember(index, output);
      if (output.length != file.size ||
          (file.crc32 != null && output.crc32 != file.crc32)) {
        throw const FormatException('压缩包文件内容校验失败');
      }
    } finally {
      await output.close();
    }
    final target = File(outputPath);
    await target.parent.create(recursive: true);
    await File(temporaryPath).rename(outputPath);
  }
}

class _ArchiveInspection {
  const _ArchiveInspection({
    required this.decodedFiles,
    required this.canCompatibilityOpen,
  });
  final List<_ArchiveEntryMetadata> decodedFiles;
  final bool canCompatibilityOpen;
}

class _ArchiveEntryMetadata {
  const _ArchiveEntryMetadata({
    required this.fileIndex,
    required this.decodedPath,
    required this.size,
    required this.packedSize,
  });
  final int fileIndex;
  final String decodedPath;
  final int size;
  final int packedSize;
}

// Enforce the advertised size while streaming, instead of trusting ZIP headers
// or retaining decompressed bytes to verify the CRC after extraction.
class _CheckedArchiveOutput extends OutputFileStream {
  factory _CheckedArchiveOutput(String path, int maxLength, bool checkCrc) =>
      _CheckedArchiveOutput._(
        FileHandle(path, mode: FileAccess.write),
        maxLength,
        checkCrc,
      );

  _CheckedArchiveOutput._(this._handle, this.maxLength, this.checkCrc)
    : super.withFileHandle(_handle);

  final FileHandle _handle;
  final int maxLength;
  final bool checkCrc;
  int _crc = 0xffffffff;
  int get crc32 => _crc ^ 0xffffffff;

  @override
  Future<void> close() async {
    try {
      flush();
    } finally {
      // OutputFileStream.close flushes before closing. Still close the handle
      // when a disk write fails during flush, so pending files can be removed.
      await _handle.close();
    }
  }

  void _checkLength(int added) {
    if (length + added > maxLength) {
      throw const FormatException('压缩包文件展开后超出声明大小');
    }
  }

  @override
  void writeByte(int value) {
    _checkLength(1);
    if (checkCrc) _crc = getCrc32Byte(_crc, value);
    super.writeByte(value);
  }

  @override
  void writeBytes(List<int> bytes, {int? length}) {
    final count = length ?? bytes.length;
    _checkLength(count);
    if (!checkCrc) {
      super.writeBytes(bytes, length: count);
      return;
    }
    if (count == bytes.length) {
      _crc = getCrc32(bytes, crc32) ^ 0xffffffff;
    } else {
      for (var i = 0; i < count; i += 1) {
        _crc = getCrc32Byte(_crc, bytes[i]);
      }
    }
    super.writeBytes(bytes, length: count);
  }
}
