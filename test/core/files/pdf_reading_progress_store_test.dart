import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learn_y/core/database/database.dart';
import 'package:learn_y/core/files/file_models.dart';
import 'package:learn_y/core/files/preview/pdf_reading_progress_store.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory directory;
  late File file;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('learny-pdf-progress-');
    file = File(p.join(directory.path, 'lecture.pdf'));
    await file.writeAsString('a saved file');
  });

  tearDown(() => directory.delete(recursive: true));

  test('reopening waits for the latest page and survives a restart', () async {
    final sqliteFile = File(p.join(directory.path, 'cache.sqlite'));
    final database = AppDatabase(NativeDatabase(sqliteFile));
    try {
      final store = PdfReadingProgressStore(database);
      final progress = (await _load(store, file))!;
      expect(progress.page, 1);

      final saves = [store.save(progress, 2), store.save(progress, 7)];
      expect((await _load(store, file))!.page, 7);
      await Future.wait(saves);
    } finally {
      await database.close();
    }

    final restarted = AppDatabase(NativeDatabase(sqliteFile));
    try {
      final store = PdfReadingProgressStore(restarted);
      final progress = (await _load(store, file))!;
      expect(progress.page, 7);

      await store.save(progress, 1);
      expect((await _load(store, file))!.page, 1);
    } finally {
      await restarted.close();
    }
  });

  test('isolates accounts, documents and same-path PDF replacements', () async {
    final database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final store = PdfReadingProgressStore(database);
    final original = (await _load(store, file))!;
    await store.save(original, 13);

    expect((await _load(store, file, account: 'student-b'))!.page, 1);
    expect(
      (await _load(store, file, assetKey: 'archive::lecture.pdf'))!.page,
      1,
    );
    expect(await _load(store, file, account: ''), isNull);

    // As with an update, the logical key and final path stay the same.
    final oldLength = await file.length();
    await file.rename(p.join(directory.path, 'lecture.legacy.pdf'));
    await file.writeAsString('a newer file');
    await file.setLastModified(DateTime.utc(2026, 12, 1));
    expect(await file.length(), oldLength);
    final replacement = (await _load(store, file))!;
    expect(replacement.page, 1);
    await store.save(replacement, 4);

    // A late save from the old reader stays tied to the old file version.
    await store.save(original, 14);
    expect((await _load(store, file))!.page, 4);
  });
}

Future<PdfReadingProgress?> _load(
  PdfReadingProgressStore store,
  File file, {
  String account = 'student-a',
  String assetKey = 'lecture',
}) {
  return store.load(
    account: account,
    item: FileDetailItem.fromAttachment(
      attachment: FileAttachment(
        id: assetKey,
        name: 'lecture.pdf',
        downloadUrl: '',
        previewUrl: '',
        size: '',
      ),
      courseId: 'course',
      courseName: 'Course',
    ),
    localPath: file.path,
  );
}
