import 'dart:async';

import 'package:archive/archive_io.dart';

/// Worker-local source. A read either requests one member or walks the index
/// in order, so sequential formats can keep a single decoder for solid runs.
abstract interface class ArchiveSource {
  List<ArchiveMember> get members;
  bool get canCompatibilityOpen;
  void writeMember(int index, OutputStream output);
  FutureOr<void> close();
}

/// Metadata only. Handles, buffers and decoder state stay inside the worker.
final class ArchiveMember {
  const ArchiveMember(this.path, this.size, {this.crc32, this.packedSize = 0});

  final String path;
  final int size;
  final int packedSize;

  /// Null when the reader itself verifies integrity during decoding.
  final int? crc32;
}

final class ArchivePreviewException implements Exception {
  const ArchivePreviewException(this.message);
  final String message;

  @override
  String toString() => message;
}
