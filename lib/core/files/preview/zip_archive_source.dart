import 'package:archive/archive_io.dart';

import 'archive_entry_name_decoder.dart';
import 'archive_source.dart';
import 'file_preview_models.dart';

final class ZipArchiveSource implements ArchiveSource {
  ZipArchiveSource._(
    this._input,
    this._files,
    this.members,
    this.canCompatibilityOpen,
  );

  static Future<ZipArchiveSource> open(
    String path, {
    required ArchiveEntryNameDecoder nameDecoder,
    required ArchiveNameDecodingMode mode,
    required int maxEntries,
  }) async {
    final input = InputFileStream(path);
    try {
      final decoder = ZipDecoder();
      final archive = decoder.decodeStream(input);
      if (archive.files.length > maxEntries) {
        throw const FormatException('压缩包条目过多，暂不支持内置浏览');
      }
      final directory = decoder.directory;
      final bytes = input
          .subset(
            position: directory.centralDirectoryOffset,
            length: directory.centralDirectorySize,
          )
          .toUint8List();
      final files = archive.files.where((file) => file.isFile).toList();
      List<String> decode(ArchiveNameDecodingMode mode) {
        final plan = nameDecoder.decode(
          bytes: bytes,
          decoder: decoder,
          mode: mode,
          bytesOffset: directory.centralDirectoryOffset,
        );
        if (plan.entries.length != files.length ||
            plan.entries.indexed.any((pair) => pair.$1 != pair.$2.fileIndex)) {
          return [for (final file in files) file.name];
        }
        return [for (final entry in plan.entries) entry.decodedPath];
      }

      final standard = decode(ArchiveNameDecodingMode.standard);
      final compatibility = decode(ArchiveNameDecodingMode.compatibility);
      final names = mode == ArchiveNameDecodingMode.standard
          ? standard
          : compatibility;
      final members = [
        for (final (index, file) in files.indexed)
          ArchiveMember(
            names[index].isEmpty ? file.name : names[index],
            file.size,
            crc32: file.crc32,
          ),
      ];
      return ZipArchiveSource._(
        input,
        files,
        members,
        standard.indexed.any((pair) => pair.$2 != compatibility[pair.$1]),
      );
    } catch (_) {
      await input.close();
      rethrow;
    }
  }

  final InputFileStream _input;
  final List<ArchiveFile> _files;
  @override
  final List<ArchiveMember> members;
  @override
  final bool canCompatibilityOpen;

  @override
  void writeMember(int index, OutputStream output) =>
      _files[index].writeContent(output);

  @override
  Future<void> close() => _input.close();
}
