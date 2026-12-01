import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learn_y/core/api/models.dart' as api;
import 'package:learn_y/core/database/database.dart';
import 'package:learn_y/core/files/file_repository.dart';
import 'package:path/path.dart' as p;

class _VersionSevenDatabase extends AppDatabase {
  _VersionSevenDatabase(super.executor);

  @override
  int get schemaVersion => 7;
}

void main() {
  test('backfills the on-disk time for valid legacy downloads once', () async {
    final directory = await Directory.systemTemp.createTemp('learny-versions-');
    addTearDown(() => directory.delete(recursive: true));
    final payload = File(p.join(directory.path, 'cached.pdf'));
    await payload.writeAsString('course file');
    await payload.setLastModified(DateTime.utc(2026, 4, 1));
    final cachedTime = (await payload.lastModified()).toUtc().toIso8601String();
    final empty = await File(p.join(directory.path, 'empty.pdf')).create();
    final sqliteFile = File(p.join(directory.path, 'cache.sqlite'));

    final legacy = _VersionSevenDatabase(NativeDatabase(sqliteFile));
    try {
      final paths = {
        'valid': payload.path,
        'missing': p.join(directory.path, 'missing.pdf'),
        'directory': directory.path,
        'empty': empty.path,
        'not-downloaded': payload.path,
      };
      for (final MapEntry(key: id, value: path) in paths.entries) {
        await legacy.upsertFile(_file(id));
        await legacy.updateFileDownloadState(
          id,
          id == 'not-downloaded' ? 'failed' : 'downloaded',
          path,
        );
      }
      await legacy.customStatement(
        'ALTER TABLE course_files DROP COLUMN local_version_time',
      );
    } finally {
      await legacy.close();
    }

    for (var launch = 0; launch < 2; launch++) {
      final database = AppDatabase(NativeDatabase(sqliteFile));
      try {
        final files = {
          for (final file in await database.getAllFiles()) file.id: file,
        };
        final valid = files.remove('valid')!;
        expect(valid.localVersionTime, cachedTime);
        expect(valid.localFilePath, payload.path);
        expect(valid.uploadTime, '2026-04-15 12:00:00');
        expect(
          files.values.map((file) => file.localVersionTime),
          everyElement(isNull),
        );
      } finally {
        await database.close();
      }
      await payload.setLastModified(DateTime.utc(2026, 4, 2));
    }
  });

  test('sync and path changes preserve the downloaded version', () async {
    final database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = DriftFileRepository(database);
    await database.upsertFile(_file('file'));
    await repository.updateDownloadState(
      'file',
      'downloaded',
      '/cache/file.pdf',
      localVersionTime: '2026-04-15 12:00:00',
    );

    await repository.saveRemoteFiles(
      courseId: 'course',
      files: [
        const api.CourseFile(
          id: 'file',
          fileId: 'remote-file',
          title: 'Course file',
          description: '',
          rawSize: 14,
          size: '14 B',
          uploadTime: '2026-04-16 12:00:00',
          publishTime: '2026-04-16 12:00:00',
          fileType: 'pdf',
          downloadUrl: '/download',
          previewUrl: '/preview',
          isNew: false,
          markedImportant: false,
          visitCount: 0,
          downloadCount: 0,
          remoteFile: api.RemoteFile(
            id: 'remote-file',
            name: 'Course file',
            size: '14 B',
            downloadUrl: '/download',
            previewUrl: '/preview',
          ),
        ),
      ],
    );
    await database.updateFileLocalPath('file', '/moved/file.pdf');
    final updated = (await database.getFileById('file'))!;
    expect(updated.uploadTime, '2026-04-16 12:00:00');
    expect(updated.localVersionTime, '2026-04-15 12:00:00');
    expect(updated.localFilePath, '/moved/file.pdf');

    await repository.updateDownloadState(
      'file',
      'downloaded',
      '/moved/file.pdf',
      localVersionTime: updated.uploadTime,
    );
    expect(
      (await database.getFileById('file'))!.localVersionTime,
      updated.uploadTime,
    );

    await repository.updateDownloadState('file', 'none', null);
    expect((await database.getFileById('file'))!.localVersionTime, isNull);
  });
}

CourseFilesCompanion _file(String id) => CourseFilesCompanion.insert(
  id: id,
  courseId: 'course',
  fileId: 'remote-file',
  title: 'Course file',
  uploadTime: '2026-04-15 12:00:00',
  downloadUrl: '/download',
  previewUrl: '/preview',
  rawSize: const Value(11),
);
