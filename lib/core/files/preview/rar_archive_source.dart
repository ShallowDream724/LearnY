import 'dart:ffi';

import 'package:archive/archive_io.dart' show OutputStream;
import 'package:ffi/ffi.dart';
// The public extractFile API buffers the entire entry. Keep the version-pinned
// native API isolated here so only the worker sees the borrowed data buffers.
// ignore: implementation_imports
import 'package:unrar/src/unrar_bindings.dart' as rar;

import 'archive_source.dart';

/// Listing never inflates data. Extraction uses RAR_TEST, so UnRAR checks the
/// file hash and sends bytes to our sink without ever opening an archive path.
final class RarArchiveSource implements ArchiveSource {
  RarArchiveSource._(this._path, this.members);

  static RarArchiveSource open(String path, {required int maxEntries}) {
    final archive = _RarCursor.open(path, rar.RAR_OM_LIST_INCSPLIT);
    try {
      final files = <ArchiveMember>[];
      var count = 0;
      while (archive.next()) {
        if (++count > maxEntries) {
          throw const FormatException('压缩包条目过多，暂不支持内置浏览');
        }
        if (archive.isRegularFile) {
          files.add(archive.member);
        }
        archive.skip();
      }
      return RarArchiveSource._(path, files);
    } finally {
      archive.close();
    }
  }

  final String _path;
  @override
  final List<ArchiveMember> members;
  @override
  bool get canCompatibilityOpen => false;
  _RarCursor? _cursor;
  int _nextIndex = 0;

  @override
  void writeMember(int index, OutputStream output) {
    final cursor = _cursor ??= _RarCursor.open(_path, rar.RAR_OM_EXTRACT);
    while (cursor.next()) {
      if (cursor.isRegularFile) {
        final expected = members[_nextIndex];
        final current = cursor.member;
        if (expected.path != current.path || expected.size != current.size) {
          throw const ArchivePreviewException('压缩包已更新，请重新打开');
        }
        if (_nextIndex++ == index) {
          cursor.writeTo(output);
          return;
        }
      }
      cursor.skip();
    }
    throw const ArchivePreviewException('找不到该文件，请重新打开压缩包');
  }

  @override
  void close() => _cursor?.close();
}

typedef _RarCallback = Int Function(UnsignedInt, IntPtr, IntPtr, IntPtr);

final class _RarCursor {
  _RarCursor._(this._mode);
  final int _mode;
  final _arena = Arena();
  Pointer<Void> _handle = nullptr;
  late final _callback = NativeCallable<_RarCallback>.isolateLocal(
    _receive,
    exceptionalReturn: -1,
  );
  late final _header = _arena<rar.RARHeaderDataEx>();
  OutputStream? _sink;
  Object? _writeFailure;
  bool _solid = false;

  static _RarCursor open(String path, int mode) {
    final cursor = _RarCursor._(mode);
    try {
      cursor._open(path);
      return cursor;
    } catch (_) {
      cursor.close();
      rethrow;
    }
  }

  void _open(String path) {
    // wchar_t uses UTF-16 on Windows and UTF-32 on Android.
    final units = sizeOf<WChar>() == 2 ? path.codeUnits : path.runes.toList();
    final name = _arena<WChar>(units.length + 1);
    for (var i = 0; i < units.length; i++) {
      name[i] = units[i];
    }
    name[units.length] = 0;
    final data = _arena<rar.RAROpenArchiveDataEx>();
    data.ref
      ..ArcNameW = name
      ..OpenMode = _mode
      ..Callback = _callback.nativeFunction;
    _handle = rar.RAROpenArchiveEx(data);
    _check(data.ref.OpenResult);
    if (_handle == nullptr) throw const ArchivePreviewException('RAR 文件无法打开');
    if (data.ref.Flags & rar.ROADF_VOLUME != 0) throw _multiVolume;
    _solid = data.ref.Flags & rar.ROADF_SOLID != 0;
    _header.ref
      ..FileNameEx = _arena<WChar>(_nameCapacity)
      ..FileNameExSize = _nameCapacity;
  }

  // One extra code unit distinguishes a truncated name from a valid path.
  static const _nameCapacity = 4096 + 2;
  static const _multiVolume = ArchivePreviewException('分卷 RAR 请用外部应用打开');
  static const _encrypted = ArchivePreviewException('加密 RAR 请用外部应用打开');
  static const _largeDictionary = ArchivePreviewException('解压所需内存较大，请用外部应用打开');

  bool next() {
    final result = rar.RARReadHeaderEx(_handle, _header);
    if (result == rar.ERAR_END_ARCHIVE) return false;
    _check(result);
    if (_header.ref.Flags & (rar.RHDF_SPLITAFTER | rar.RHDF_SPLITBEFORE) != 0) {
      throw _multiVolume;
    }
    return true;
  }

  bool get isRegularFile =>
      _header.ref.Flags & rar.RHDF_DIRECTORY == 0 && _header.ref.RedirType == 0;

  ArchiveMember get member {
    final header = _header.ref;
    final name = <int>[];
    for (var i = 0; i < _nameCapacity; i++) {
      final unit = header.FileNameEx[i];
      if (unit == 0) break;
      if (i >= _nameCapacity - 2) {
        throw const ArchivePreviewException('压缩包内路径过长，请用外部应用打开');
      }
      name.add(unit);
    }
    return ArchiveMember(
      String.fromCharCodes(name),
      (header.UnpSizeHigh << 32) | header.UnpSize,
      packedSize: (header.PackSizeHigh << 32) | header.PackSize,
    );
  }

  void skip() => _process(rar.RAR_SKIP);

  void writeTo(OutputStream output) {
    _sink = output;
    try {
      _process(rar.RAR_TEST);
    } finally {
      _sink = null;
    }
  }

  void _process(int operation) {
    // Skipping a predecessor in a solid archive also runs its decoder.
    if (_mode == rar.RAR_OM_EXTRACT && (_solid || operation == rar.RAR_TEST)) {
      if (_header.ref.Flags & rar.RHDF_ENCRYPTED != 0) throw _encrypted;
      // UnRAR reports dictionary size in KiB. Refuse oversized allocations
      // before starting a decoder, even for a tiny output file.
      if (_header.ref.DictSize > 64 * 1024) throw _largeDictionary;
    }
    final result = rar.RARProcessFileW(_handle, operation, nullptr, nullptr);
    final failure = _writeFailure;
    if (failure != null) throw failure;
    _check(result);
  }

  int _receive(int message, int userData, int address, int length) {
    if (message != rar.UNRARCALLBACK_MESSAGES.UCM_PROCESSDATA.value) return -1;
    try {
      // The view belongs to the decoder. Consume it synchronously before
      // returning; the checked output copies or writes it immediately.
      _sink?.writeBytes(
        Pointer<Uint8>.fromAddress(address).asTypedList(length),
      );
      return 1;
    } catch (error) {
      _writeFailure = error;
      return -1;
    }
  }

  static void _check(int result) {
    switch (result) {
      case rar.ERAR_SUCCESS:
        return;
      case rar.ERAR_MISSING_PASSWORD:
      case rar.ERAR_BAD_PASSWORD:
        throw _encrypted;
      case rar.ERAR_LARGE_DICT:
      case rar.ERAR_NO_MEMORY:
        throw _largeDictionary;
      default:
        throw const ArchivePreviewException('无法读取 RAR，请检查文件是否完整或用外部应用打开');
    }
  }

  void close() {
    try {
      if (_handle != nullptr) rar.RARCloseArchive(_handle);
    } finally {
      _callback.close();
      _arena.releaseAll();
    }
  }
}
