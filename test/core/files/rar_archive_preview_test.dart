import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:learn_y/core/files/file_preview_registry.dart';
import 'package:learn_y/core/files/preview/archive_preview_service.dart';
import 'package:learn_y/core/files/preview/archive_source.dart';

void main() {
  const registry = FilePreviewRegistry();
  final descriptor = registry.describe(fileName: '资料.RAR');
  late Directory root;
  late ArchivePreviewService service;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('learny-rar-test-');
    service = ArchivePreviewService(
      registry: registry,
      resolveArchiveRootDirectory: () async => Directory('${root.path}/cache'),
    );
  });
  tearDown(() => root.delete(recursive: true));

  Future<File> fixture(int index) =>
      File('${root.path}/资料.RAR').writeAsBytes(base64Decode(_archives[index]));

  for (final (index, format) in ['RAR4', 'RAR5'].indexed) {
    test(
      '$format reads solid archives, previews one entry and extracts in order',
      () async {
        final archive = await fixture(index);
        final preview = await service.inspect(
          descriptor: descriptor,
          localPath: archive.path,
        );
        final document = preview.document;
        expect(document.fileCount, 3);
        expect(document.directoryCount, 1);
        expect(document.canCompatibilityOpen, isFalse);
        final selected = document.entries.singleWhere(
          (e) => e.displayName == '第二份.md',
        );
        expect(selected.canInlinePreview, isTrue);
        expect(selected.parentPath, '讲义');
        expect(selected.compressedSizeBytes, greaterThan(0));
        Future<String> read() => service.materializeEntry(
          courseId: 'c',
          containerAssetKey: 'file',
          containerLocalPath: archive.path,
          entry: selected,
        );
        final path = await read();
        expect(await File(path).readAsString(), '# 第二份讲义' * 16);
        final stamp = await File(path).lastModified();
        expect(await read(), path);
        expect(await File(path).lastModified(), stamp);
        expect(
          await service.listMaterializedEntries(
            courseId: 'c',
            containerAssetKey: 'file',
          ),
          {'讲义/第二份.md'},
        );
        final all = await service.extractAll(
          courseId: 'c',
          containerAssetKey: 'file',
          containerLocalPath: archive.path,
        );
        expect(all.totalBytes, 1152 + 272);
        expect(await File(path).lastModified(), stamp);
        expect(
          await File('${root.path}/cache/c/file/讲义/笔记.txt').readAsString(),
          'LearnY 1234567890 ' * 64,
        );
        expect(await File('${root.path}/cache/c/file/空.txt').length(), 0);
        await archive.rename('${archive.path}.done');
      },
    );
  }

  test(
    'rejects encrypted headers and damaged RAR files and releases the handle',
    () async {
      final archive = await fixture(2);
      await expectLater(
        service.inspect(descriptor: descriptor, localPath: archive.path),
        throwsA(
          isA<ArchivePreviewException>().having(
            (e) => e.message,
            'reason',
            contains('加密'),
          ),
        ),
      );
      await archive.writeAsString('not an archive');
      await expectLater(
        service.inspect(descriptor: descriptor, localPath: archive.path),
        throwsA(isA<ArchivePreviewException>()),
      );
      await archive.delete();
    },
  );

  test('checks compressed data and never publishes a damaged entry', () async {
    final data = base64Decode(_archives[1]);
    data[96] ^= 1; // Inside the first compressed member, after its header.
    final file = await File('${root.path}/download').writeAsBytes(data);
    final preview = await service.inspect(
      descriptor: descriptor,
      localPath: file.path,
    );
    final first = preview.document.entries.singleWhere(
      (e) => e.archiveFileIndex == 0,
    );
    await expectLater(
      service.materializeEntry(
        courseId: 'c',
        containerAssetKey: 'file',
        containerLocalPath: file.path,
        entry: first,
      ),
      throwsA(isA<ArchivePreviewException>()),
    );
    expect(
      await service.listMaterializedEntries(
        courseId: 'c',
        containerAssetKey: 'file',
      ),
      isEmpty,
    );
    await file.delete();
  });

  test('stops at archive limits before materializing files', () async {
    final archive = await fixture(1);
    for (final (maxEntries, maxBytes) in [(2, 4096), (10, 1152)]) {
      final limited = ArchivePreviewService(
        registry: registry,
        maxInspectableEntries: maxEntries,
        maxInspectableBytes: maxBytes,
        resolveArchiveRootDirectory: () async =>
            Directory('${root.path}/cache'),
      );
      await expectLater(
        limited.extractAll(
          courseId: 'c',
          containerAssetKey: 'file',
          containerLocalPath: archive.path,
        ),
        throwsFormatException,
      );
    }
    expect(await Directory('${root.path}/cache/c/file').exists(), isFalse);
  });
}

// Tiny synthetic archives made with RAR 5.71: two solid Chinese text paths
// and an empty file (RAR4 and RAR5), then a RAR5 with encrypted headers.
const _archives = [
  'UmFyIRoHADvQcwgADQAAAAAAAADgz3SAkkYAKwAAAIAEAAACltL4lZmdkV0dMyEAIAAAAOiu'
      'suS5iVznrJTorrAudHh0AItisklOXBR7QLAudHgAdADwLMFxGMGJPhQIoqQTvaD9AeYIGiC/'
      'oPvyNmZpzoVleQ2X5VtfGdb52hT6QBGHAASGdJCSNQABAAAAAAAAAAIAAAAAmZ2RXR0zEAAg'
      'AAAA56m6LnR4dAB6QHoudHgAdADwoulydHZFdJCSSgAjAAAAEAEAAAL7jWRXmZ2RXR0zJQAg'
      'AAAA6K6y5LmJXOesrOS6jOS7vS5tZACLYrJJTlwse6CMTv1OLm0AZADwgUpyCQEJPpCivB1a'
      'QYoj4faoxvQWGMec+ZVf+tEEGJrFYOXcjUDoynTwkjEAAAAAAAAAAAACAAAAAJmdkV0UMAwA'
      'EAAAAOiusuS5iQCLYLJJTgDwgUpyxD17AEAHAA==',
  'UmFyIRoHAQAJ78hvCwEFBwQGAQGAgIAAuiv+Ai0CAwu1AASACSCW0viVgBsAEeiusuS5iS/n'
      'rJTorrAudHh0CgMCrLztBhyO3QHCqjI2AFFPdgM8V9J2A93P3g7AVihaoYWkYoihWIxv0hlq'
      '1Z9Z9tC3Ng9gffkKY6Eq9DrZIPT4GxAjAgMLgAAEgAAgAAAAAMAbAAfnqboudHh0CgMCIuXu'
      'BhyO3QHlYqklLwIDC48ABJACIPuNZFfAGwAT6K6y5LmJL+esrOS6jOS7vS5tZAoDAgFG7gYc'
      'jt0BRxEM8DU5jeQ4zulRtHnYJnAuWCACAwsABQAQAAAAAMAAAAborrLkuYkKAwIBRu4GHI7d'
      'AR13VlEDBQQA',
  'UmFyIRoHAQBd6+gkIQQAAAEPzUHOcaxFCgIdTlJxKU6aMhqWsmH4ZYGVRgYxJMr1TqmZTzv7'
      'u88KBuPT9oBvaUKvLOk6jl7pMWNg1DGdtyIhQ161CDe5P12+TZHB/Airq3Bu4wmZHYmAhPkn'
      'JSkt11xUgvs6fCvMUGMUcrdxi1GzxNJJYCwH2dsKzL35aeW4Wxm/LxnX7o5Djb7IAW9HNn2F'
      'a+EXnspRlhoiwfPFAGOMK79sLvj8eGwyHQyJ8ULVfP3MbH/l9N5cXHbtfaLCtRNvFUZHMjEF'
      'gkfw+jWH',
];
