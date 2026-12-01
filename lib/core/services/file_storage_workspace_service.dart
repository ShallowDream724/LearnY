import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../database/database.dart';
import '../files/file_access_resolver.dart';
import '../providers/app_providers.dart';

typedef AppDocumentsDirectoryResolver = Future<Directory> Function();

const String primaryFileStorageFolderName = 'LearnY Files';
const List<String> legacyFileStorageFolderNames = <String>[
  'learnx_files',
  'learny_files',
];

typedef _RegisteredDownload = ({
  String id,
  String courseId,
  String title,
  String fileType,
  String? localPath,
  String? persistedFileId,
  bool isCourseFile,
});

typedef _MigrationSource = ({
  File file,
  DateTime modified,
  bool inCourseDirectory,
  bool hasLegacyName,
});

class FileStorageWorkspaceService {
  FileStorageWorkspaceService({
    required AppDatabase database,
    AppDocumentsDirectoryResolver? getDocumentsDirectory,
  }) : _database = database,
       _getDocumentsDirectory =
           getDocumentsDirectory ?? getApplicationDocumentsDirectory;

  final AppDatabase _database;
  final AppDocumentsDirectoryResolver _getDocumentsDirectory;
  final FileAccessResolver _fileAccessResolver = const FileAccessResolver();

  Future<void>? _prepareTask;

  Future<void> prepare() {
    final existingTask = _prepareTask;
    if (existingTask != null) {
      return existingTask;
    }

    final task = _prepare();
    _prepareTask = task;
    return task.catchError((error) {
      _prepareTask = null;
      throw error;
    });
  }

  Future<Directory> ensureFilesRootDirectory() async {
    await prepare();
    return _primaryRootDirectory();
  }

  Future<Directory> ensureArchiveRootDirectory() async {
    final root = await ensureFilesRootDirectory();
    return Directory(p.join(root.path, '.archive'));
  }

  Future<String> availableFilePath({
    required Directory directory,
    required String fileName,
    String? ownedPath,
  }) async {
    final extension = p.extension(fileName);
    final baseName = p.basenameWithoutExtension(fileName);
    var candidate = p.join(directory.path, fileName);
    for (var suffix = 2; ; suffix++) {
      final type = await FileSystemEntity.type(candidate, followLinks: false);
      if (type == FileSystemEntityType.notFound ||
          (type == FileSystemEntityType.file &&
              ownedPath != null &&
              p.equals(candidate, ownedPath))) {
        return candidate;
      }
      candidate = p.join(directory.path, '$baseName ($suffix)$extension');
    }
  }

  Future<Directory> ensureCourseDirectory({
    required String courseId,
    String? courseName,
  }) async {
    await prepare();

    final root = await _primaryRootDirectory();
    final directoryName = await _preferredCourseDirectoryName(
      courseId: courseId,
      fallbackCourseName: courseName,
    );
    final preferredDirectory = Directory(p.join(root.path, directoryName));
    if (await preferredDirectory.exists()) {
      return preferredDirectory;
    }

    final legacyDirectory = Directory(
      p.join(root.path, _sanitizePathSegment(courseId)),
    );
    if (await legacyDirectory.exists() &&
        !p.equals(legacyDirectory.path, preferredDirectory.path)) {
      await _migrateLegacyRoot(legacyDirectory, preferredDirectory);
      return preferredDirectory;
    }

    await preferredDirectory.create(recursive: true);
    return preferredDirectory;
  }

  Future<void> _prepare() async {
    final primaryRoot = await _primaryRootDirectory();
    final legacyRoots = await _legacyRootDirectories();

    for (final legacyRoot in legacyRoots) {
      if (!p.equals(legacyRoot.path, primaryRoot.path) &&
          await legacyRoot.exists()) {
        await _migrateLegacyRoot(legacyRoot, primaryRoot);
      }
    }

    await _migrateCourseDirectories(primaryRoot);
    await _migratePersistedDownloadPaths(primaryRoot);
  }

  Future<Directory> _primaryRootDirectory() async {
    final documentsDirectory = await _getDocumentsDirectory();
    return Directory(
      p.join(documentsDirectory.path, primaryFileStorageFolderName),
    );
  }

  Future<List<Directory>> _legacyRootDirectories() async {
    final documentsDirectory = await _getDocumentsDirectory();
    return legacyFileStorageFolderNames
        .map((name) => Directory(p.join(documentsDirectory.path, name)))
        .toList(growable: false);
  }

  Future<void> _migrateLegacyRoot(
    Directory legacyRoot,
    Directory primaryRoot,
  ) async {
    if (await FileSystemEntity.type(legacyRoot.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      return;
    }
    final registrationsByPath = <String, List<_RegisteredDownload>>{};
    for (final registration in await _registeredDownloads()) {
      final path = registration.localPath;
      if (path != null && path.isNotEmpty) {
        registrationsByPath
            .putIfAbsent(_pathKey(path), () => [])
            .add(registration);
      }
    }
    await _mergeDirectoryContents(
      source: legacyRoot,
      target: primaryRoot,
      registrationsByPath: registrationsByPath,
    );
  }

  Future<void> _mergeDirectoryContents({
    required Directory source,
    required Directory target,
    required Map<String, List<_RegisteredDownload>> registrationsByPath,
  }) async {
    if (!await _tryCreateDirectory(target)) {
      return;
    }

    await for (final entity in source.list(
      recursive: false,
      followLinks: false,
    )) {
      final fileName = p.basename(entity.path);
      if (entity is Directory) {
        await _mergeDirectoryContents(
          source: entity,
          target: Directory(p.join(target.path, fileName)),
          registrationsByPath: registrationsByPath,
        );
      } else if (entity is File) {
        final copiedFile = await _copyToAvailablePath(
          source: entity,
          directory: target,
          fileName: fileName,
          modified: (await entity.stat()).modified,
        );
        if (copiedFile != null) {
          final registrations =
              registrationsByPath[_pathKey(entity.path)] ?? const [];
          await _recordCopiedPath(registrations, copiedFile);
          await _tryDelete(entity);
        }
      }
    }
    await _tryDelete(source);
  }

  Future<bool> _tryCreateDirectory(Directory directory) async {
    final type = await FileSystemEntity.type(
      directory.path,
      followLinks: false,
    );
    if (type == FileSystemEntityType.directory) {
      return true;
    }
    if (type != FileSystemEntityType.notFound) {
      return false;
    }
    try {
      await directory.create(recursive: true);
      return true;
    } on FileSystemException {
      return false;
    }
  }

  Future<void> _tryDelete(FileSystemEntity entity) async {
    try {
      await entity.delete();
    } on FileSystemException {
      // Keep locked files and directories with remaining contents.
    }
  }

  Future<List<_RegisteredDownload>> _registeredDownloads() async {
    final files = await _database.getAllFiles();
    final cachedAssets = await _database.getAllCachedAssets();
    return [
      for (final file in files)
        (
          id: file.id,
          courseId: file.courseId,
          title: file.title,
          fileType: file.fileType,
          localPath: file.localFilePath,
          persistedFileId: file.id,
          isCourseFile: true,
        ),
      for (final asset in cachedAssets)
        (
          id: asset.assetKey,
          courseId: asset.courseId,
          title: asset.title,
          fileType: asset.fileType,
          localPath: asset.localPath,
          persistedFileId: asset.persistedFileId,
          isCourseFile: false,
        ),
    ];
  }

  Future<void> _recordCopiedPath(
    List<_RegisteredDownload> registrations,
    File copy,
  ) async {
    try {
      await _updateRegistrations(registrations, copy.path);
    } catch (_) {
      await _tryDelete(copy);
      rethrow;
    }
  }

  Future<void> _updateRegistrations(
    List<_RegisteredDownload> registrations,
    String path,
  ) async {
    final changed = registrations.where(
      (registration) =>
          registration.localPath != path &&
          (!registration.isCourseFile ||
              (registration.localPath?.isNotEmpty ?? false)),
    );
    if (changed.isEmpty) {
      return;
    }
    await _database.transaction(() async {
      for (final registration in changed) {
        if (registration.isCourseFile) {
          await _database.updateFileLocalPath(registration.id, path);
        } else {
          await _database.updateCachedAssetLocalPath(registration.id, path);
        }
      }
    });
  }

  Future<void> _migrateCourseDirectories(Directory primaryRoot) async {
    final courses = await _database.getAllCourses();
    if (courses.isEmpty) {
      return;
    }

    final directoryNamesByCourseId = _directoryNamesByCourseId(courses);
    for (final course in courses) {
      final directoryName = directoryNamesByCourseId[course.id];
      if (directoryName == null || directoryName.isEmpty) {
        continue;
      }

      final legacyDirectory = Directory(
        p.join(primaryRoot.path, _sanitizePathSegment(course.id)),
      );
      final preferredDirectory = Directory(
        p.join(primaryRoot.path, directoryName),
      );
      if (!await legacyDirectory.exists() ||
          p.equals(legacyDirectory.path, preferredDirectory.path)) {
        continue;
      }

      await _migrateLegacyRoot(legacyDirectory, preferredDirectory);
    }
  }

  Future<void> _migratePersistedDownloadPaths(Directory primaryRoot) async {
    final courses = await _database.getAllCourses();
    if (courses.isEmpty) {
      return;
    }

    final directoryNamesByCourseId = _directoryNamesByCourseId(courses);
    final registrations = await _registeredDownloads();
    final courseFileKeys = {
      for (final row in registrations)
        if (row.isCourseFile) (row.courseId, row.id),
    };
    final downloads = <(String, String, bool), List<_RegisteredDownload>>{};
    for (final row in registrations) {
      final persistedId = row.persistedFileId;
      final isLinked = (persistedId?.isNotEmpty ?? false);
      final key = (
        row.courseId,
        isLinked ? persistedId! : row.id,
        isLinked || courseFileKeys.contains((row.courseId, row.id)),
      );
      downloads.putIfAbsent(key, () => []).add(row);
    }

    // Multiple logical downloads can reference the same legacy path.
    final references = <String, int>{};
    for (final download in downloads.values) {
      for (final path in _recordedPaths(download).keys) {
        references.update(path, (count) => count + 1, ifAbsent: () => 1);
      }
    }

    for (final download in downloads.values) {
      final record = download.first;
      final courseDirectoryName = directoryNamesByCourseId[record.courseId];
      if (courseDirectoryName == null) {
        continue;
      }
      final directory = Directory(
        p.join(primaryRoot.path, courseDirectoryName),
      );
      final fileName = _fileAccessResolver
          .resolve(title: record.title, fileType: record.fileType)
          .storedFileName;
      final source = await _selectMigrationSource(
        download,
        directory,
        fileName,
      );
      if (source == null) {
        continue;
      }

      final shared = references[_pathKey(source.file.path)]! > 1;
      if (source.inCourseDirectory && !source.hasLegacyName && !shared) {
        await _updateRegistrations(download, source.file.path);
        continue;
      }

      final copiedFile = await _copyToAvailablePath(
        source: source.file,
        directory: directory,
        fileName: fileName,
        modified: source.modified,
      );
      if (copiedFile == null) {
        continue;
      }
      await _recordCopiedPath(download, copiedFile);
      if (source.inCourseDirectory && source.hasLegacyName && !shared) {
        await _tryDelete(source.file);
      }
    }
  }

  Map<String, String> _recordedPaths(List<_RegisteredDownload> registrations) {
    return {
      for (final row in registrations)
        if (row.localPath case final path? when path.isNotEmpty)
          _pathKey(path): p.normalize(path),
    };
  }

  Future<_MigrationSource?> _selectMigrationSource(
    List<_RegisteredDownload> download,
    Directory directory,
    String expectedFileName,
  ) async {
    final legacySuffixes = {
      for (final row in download) ' [${encodeFileStorageIdentity(row.id)}]',
      for (final row in download)
        if (row.persistedFileId case final id? when id.isNotEmpty)
          ' [${encodeFileStorageIdentity(id)}]',
    };
    _MigrationSource? selected;
    for (final path in _recordedPaths(download).values) {
      if (await FileSystemEntity.type(path, followLinks: false) !=
          FileSystemEntityType.file) {
        continue;
      }
      final file = File(path);
      final stat = await file.stat();
      if (stat.type != FileSystemEntityType.file) {
        continue;
      }
      final baseName = p.basenameWithoutExtension(path);
      final unnumberedBaseName = baseName.replaceFirst(
        RegExp(r' \((?:[2-9]|[1-9]\d+)\)$'),
        '',
      );
      final isExpectedName =
          p.equals(p.basename(path), expectedFileName) ||
          p.equals('$unnumberedBaseName${p.extension(path)}', expectedFileName);
      final hasLegacyName =
          !isExpectedName && legacySuffixes.any(unnumberedBaseName.endsWith);
      final inCourseDirectory = p.equals(file.parent.path, directory.path);
      final isReadable = inCourseDirectory && !hasLegacyName;
      if (selected == null ||
          stat.modified.isAfter(selected.modified) ||
          (stat.modified == selected.modified &&
              isReadable &&
              (!selected.inCourseDirectory || selected.hasLegacyName))) {
        selected = (
          file: file,
          modified: stat.modified,
          inCourseDirectory: inCourseDirectory,
          hasLegacyName: hasLegacyName,
        );
      }
    }
    return selected;
  }

  Future<File?> _copyToAvailablePath({
    required File source,
    required Directory directory,
    required String fileName,
    required DateTime modified,
  }) async {
    if (!await _tryCreateDirectory(directory)) {
      return null;
    }
    try {
      final target = File(
        await availableFilePath(directory: directory, fileName: fileName),
      );
      // Reserve the path before copying so an existing entry stays untouched.
      await target.create(exclusive: true);
      try {
        await source.copy(target.path);
        await target.setLastModified(modified);
      } catch (_) {
        await _tryDelete(target);
        rethrow;
      }
      return target;
    } on FileSystemException {
      return null;
    }
  }

  Future<String> _preferredCourseDirectoryName({
    required String courseId,
    String? fallbackCourseName,
  }) async {
    final course = await _database.getCourseById(courseId);
    return _displayDirectoryNameForCourse(
      courseId: courseId,
      courseName: course?.name ?? fallbackCourseName,
      semesterId: null,
    );
  }

  Map<String, String> _directoryNamesByCourseId(List<Course> courses) {
    final result = <String, String>{};
    for (final course in courses) {
      result[course.id] = _displayDirectoryNameForCourse(
        courseId: course.id,
        courseName: course.name,
        semesterId: null,
      );
    }
    return result;
  }

  String _displayDirectoryNameForCourse({
    required String courseId,
    required String? courseName,
    required String? semesterId,
  }) {
    final baseName = _sanitizePathSegment(courseName ?? '');
    final identity = encodeFileStorageIdentity(courseId);
    if (baseName.isEmpty || baseName == '_') {
      return identity.isEmpty ? '_' : identity;
    }
    return identity.isEmpty ? baseName : '$baseName [$identity]';
  }

  String _pathKey(String path) {
    final normalized = p.normalize(path);
    return Platform.isWindows ? normalized.toLowerCase() : normalized;
  }

  String _sanitizePathSegment(String value) {
    final collapsedWhitespace = value.replaceAll(RegExp(r'\s+'), ' ').trim();
    final withoutIllegalCharacters = collapsedWhitespace.replaceAll(
      RegExp(r'[\\/:*?"<>|\x00-\x1F]'),
      '_',
    );
    final withoutTrailingDotsOrSpaces = withoutIllegalCharacters.replaceFirst(
      RegExp(r'[\. ]+$'),
      '',
    );
    final normalized = withoutTrailingDotsOrSpaces.trim();
    if (normalized.isEmpty) {
      return '_';
    }

    const reservedDeviceNames = <String>{
      'CON',
      'PRN',
      'AUX',
      'NUL',
      'COM1',
      'COM2',
      'COM3',
      'COM4',
      'COM5',
      'COM6',
      'COM7',
      'COM8',
      'COM9',
      'LPT1',
      'LPT2',
      'LPT3',
      'LPT4',
      'LPT5',
      'LPT6',
      'LPT7',
      'LPT8',
      'LPT9',
    };
    if (reservedDeviceNames.contains(normalized.toUpperCase())) {
      return '${normalized}_';
    }

    return normalized;
  }
}

final fileStorageWorkspaceServiceProvider =
    Provider<FileStorageWorkspaceService>((ref) {
      return FileStorageWorkspaceService(database: ref.watch(databaseProvider));
    });
