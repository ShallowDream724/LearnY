import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../database/app_state_keys.dart';
import '../../database/database.dart';
import '../../providers/app_providers.dart';
import '../file_models.dart';

class PdfReadingProgress {
  const PdfReadingProgress._(this._storageKey, this.fileVersion, this.page);

  final String _storageKey;
  final String fileVersion;
  final int page;
}

class PdfReadingProgressStore {
  PdfReadingProgressStore(this._database);

  final AppDatabase _database;
  final _pendingWrites = <String, Future<void>>{};

  Future<PdfReadingProgress?> load({
    required String account,
    required FileDetailItem item,
    required String localPath,
  }) async {
    final owner = account.trim();
    if (owner.isEmpty) return null;

    try {
      final stat = await File(localPath).stat();
      if (stat.type != FileSystemEntityType.file || stat.size == 0) return null;

      // A replaced file can keep its logical asset key and its path.
      final fileVersion = jsonEncode([
        stat.size,
        stat.modified.microsecondsSinceEpoch,
        stat.changed.microsecondsSinceEpoch,
      ]);
      final documentKey = jsonEncode([
        owner,
        item.sourceKind,
        item.courseId,
        item.cacheKey,
        fileVersion,
      ]);
      final key = '${AppStateKeys.pdfReadingProgressPrefix}::$documentKey';
      // A reader can reopen before its predecessor's last save has finished.
      await _pendingWrites[key];
      final storedPage = int.tryParse(await _database.getState(key) ?? '');
      return PdfReadingProgress._(
        key,
        fileVersion,
        storedPage != null && storedPage > 0 ? storedPage : 1,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> save(PdfReadingProgress progress, int page) async {
    if (page < 1) return;

    final key = progress._storageKey;
    final previous = _pendingWrites[key] ?? Future<void>.value();
    final write = previous
        .then((_) => _database.setState(key, page.toString()))
        .catchError((Object _) {});
    _pendingWrites[key] = write;
    await write;
    if (identical(_pendingWrites[key], write)) _pendingWrites.remove(key);
  }
}

final pdfReadingProgressStoreProvider = Provider<PdfReadingProgressStore>((
  ref,
) {
  return PdfReadingProgressStore(ref.watch(databaseProvider));
});
