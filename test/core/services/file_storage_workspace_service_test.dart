import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learn_y/core/database/database.dart';
import 'package:learn_y/core/services/file_storage_workspace_service.dart';
import 'package:path/path.dart' as p;

void main() {
  group('FileStorageWorkspaceService', () {
    test('creates the LearnY workspace directly for fresh installs', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      final documentsDirectory = await Directory.systemTemp.createTemp(
        'learny-fresh-workspace-',
      );
      addTearDown(() async {
        if (await documentsDirectory.exists()) {
          await documentsDirectory.delete(recursive: true);
        }
      });

      await db.upsertCourse(
        CoursesCompanion.insert(
          id: 'course-1',
          name: '软件工程',
          chineseName: '软件工程',
          courseType: 'student',
          semesterId: '2026-spring',
        ),
      );

      final service = FileStorageWorkspaceService(
        database: db,
        getDocumentsDirectory: () async => documentsDirectory,
      );

      final root = await service.ensureFilesRootDirectory();
      final courseDir = await service.ensureCourseDirectory(
        courseId: 'course-1',
      );

      expect(root.path, endsWith('LearnY Files'));
      expect(await root.exists(), isTrue);
      expect(courseDir.path, endsWith('软件工程 [course-1]'));
      expect(await courseDir.exists(), isTrue);
      expect(
        await Directory(
          '${documentsDirectory.path}${Platform.pathSeparator}learnx_files',
        ).exists(),
        isFalse,
      );
    });

    test(
      'migrates legacy LearnX storage into the LearnY workspace and rewrites persisted paths',
      () async {
        final db = AppDatabase(NativeDatabase.memory());
        addTearDown(db.close);

        final documentsDirectory = await Directory.systemTemp.createTemp(
          'learny-file-workspace-',
        );
        addTearDown(() async {
          if (await documentsDirectory.exists()) {
            await documentsDirectory.delete(recursive: true);
          }
        });

        final legacyRoot = Directory(
          '${documentsDirectory.path}${Platform.pathSeparator}learnx_files',
        );
        final legacyCourseDir = Directory(
          '${legacyRoot.path}${Platform.pathSeparator}course-1',
        );
        await legacyCourseDir.create(recursive: true);

        final legacyFile = File(
          '${legacyCourseDir.path}${Platform.pathSeparator}notes.pdf',
        );
        await legacyFile.writeAsString('hello');

        await db.upsertCourse(
          CoursesCompanion.insert(
            id: 'course-1',
            name: '软件工程',
            chineseName: '软件工程',
            courseType: 'student',
            semesterId: '2026-spring',
          ),
        );

        await db.upsertFile(
          CourseFilesCompanion.insert(
            id: 'file-1',
            courseId: 'course-1',
            fileId: 'remote-1',
            title: 'notes.pdf',
            uploadTime: '2026-04-12 10:00:00',
            downloadUrl: 'https://example.com/notes.pdf',
            previewUrl: 'https://example.com/notes.pdf/preview',
            localDownloadState: const Value('downloaded'),
            localFilePath: Value(legacyFile.path),
          ),
        );
        await db.upsertCachedAsset(
          CachedAssetsCompanion.insert(
            assetKey: 'file-1',
            courseId: 'course-1',
            title: 'notes.pdf',
            localPath: legacyFile.path,
            updatedAt: '2026-04-12T10:00:00.000',
          ),
        );

        final service = FileStorageWorkspaceService(
          database: db,
          getDocumentsDirectory: () async => documentsDirectory,
        );

        final root = await service.ensureFilesRootDirectory();

        expect(root.path, endsWith('LearnY Files'));
        expect(await legacyRoot.exists(), isFalse);

        final migratedFile = File(
          '${root.path}${Platform.pathSeparator}软件工程 [course-1]${Platform.pathSeparator}notes.pdf',
        );
        expect(await migratedFile.exists(), isTrue);

        final persistedFile = await db.getFileById('file-1');
        final cachedAsset = await db.getCachedAsset('file-1');
        expect(persistedFile?.localFilePath, migratedFile.path);
        expect(cachedAsset?.localPath, migratedFile.path);
      },
    );

    test(
      'renames course-id subdirectories into human-readable course names',
      () async {
        final db = AppDatabase(NativeDatabase.memory());
        addTearDown(db.close);

        final documentsDirectory = await Directory.systemTemp.createTemp(
          'learny-course-workspace-',
        );
        addTearDown(() async {
          if (await documentsDirectory.exists()) {
            await documentsDirectory.delete(recursive: true);
          }
        });

        await db.upsertCourse(
          CoursesCompanion.insert(
            id: '2025-2026-2151368409',
            name: '土力学',
            chineseName: '土力学',
            courseType: 'student',
            semesterId: '2025-fall',
          ),
        );

        final legacyRoot = Directory(
          '${documentsDirectory.path}${Platform.pathSeparator}learnx_files',
        );
        final legacyCourseDir = Directory(
          '${legacyRoot.path}${Platform.pathSeparator}2025-2026-2151368409',
        );
        await legacyCourseDir.create(recursive: true);

        final legacyFile = File(
          '${legacyCourseDir.path}${Platform.pathSeparator}week1.pdf',
        );
        await legacyFile.writeAsString('slides');

        await db.upsertFile(
          CourseFilesCompanion.insert(
            id: 'file-1',
            courseId: '2025-2026-2151368409',
            fileId: 'remote-1',
            title: 'week1.pdf',
            uploadTime: '2026-04-12 10:00:00',
            downloadUrl: 'https://example.com/week1.pdf',
            previewUrl: 'https://example.com/week1.pdf/preview',
            localDownloadState: const Value('downloaded'),
            localFilePath: Value(legacyFile.path),
          ),
        );
        await db.upsertCachedAsset(
          CachedAssetsCompanion.insert(
            assetKey: 'file-1',
            courseId: '2025-2026-2151368409',
            title: 'week1.pdf',
            localPath: legacyFile.path,
            updatedAt: '2026-04-12T10:00:00.000',
          ),
        );

        final service = FileStorageWorkspaceService(
          database: db,
          getDocumentsDirectory: () async => documentsDirectory,
        );

        final root = await service.ensureFilesRootDirectory();
        final renamedCourseDir = Directory(
          '${root.path}${Platform.pathSeparator}土力学 [2025-2026-2151368409]',
        );
        final renamedFile = File(
          '${renamedCourseDir.path}${Platform.pathSeparator}week1.pdf',
        );

        expect(await renamedCourseDir.exists(), isTrue);
        expect(await renamedFile.exists(), isTrue);
        expect(
          await Directory(
            '${root.path}${Platform.pathSeparator}2025-2026-2151368409',
          ).exists(),
          isFalse,
        );

        final persistedFile = await db.getFileById('file-1');
        final cachedAsset = await db.getCachedAsset('file-1');
        expect(persistedFile?.localFilePath, renamedFile.path);
        expect(cachedAsset?.localPath, renamedFile.path);
      },
    );

    test(
      'rewrites mixed-separator persisted paths and stays idempotent across repeated prepare calls',
      () async {
        final db = AppDatabase(NativeDatabase.memory());
        addTearDown(db.close);

        final documentsDirectory = await Directory.systemTemp.createTemp(
          'learny-idempotent-workspace-',
        );
        addTearDown(() async {
          if (await documentsDirectory.exists()) {
            await documentsDirectory.delete(recursive: true);
          }
        });

        await db.upsertCourse(
          CoursesCompanion.insert(
            id: '2025-2026-2151368409',
            name: '土力学',
            chineseName: '土力学',
            courseType: 'student',
            semesterId: '2025-fall',
          ),
        );

        final legacyRoot = Directory(
          '${documentsDirectory.path}${Platform.pathSeparator}learnx_files',
        );
        final legacyCourseDir = Directory(
          '${legacyRoot.path}${Platform.pathSeparator}2025-2026-2151368409',
        );
        await legacyCourseDir.create(recursive: true);

        final legacyFile = File(
          '${legacyCourseDir.path}${Platform.pathSeparator}notes.pdf',
        );
        await legacyFile.writeAsString('hello');

        final mixedSeparatorPath =
            '${documentsDirectory.path.replaceAll('\\', '/')}/learnx_files/2025-2026-2151368409/notes.pdf';
        await db.upsertFile(
          CourseFilesCompanion.insert(
            id: 'file-1',
            courseId: '2025-2026-2151368409',
            fileId: 'remote-1',
            title: 'notes.pdf',
            uploadTime: '2026-04-12 10:00:00',
            downloadUrl: 'https://example.com/notes.pdf',
            previewUrl: 'https://example.com/notes.pdf/preview',
            localDownloadState: const Value('downloaded'),
            localFilePath: Value(mixedSeparatorPath),
          ),
        );
        await db.upsertCachedAsset(
          CachedAssetsCompanion.insert(
            assetKey: 'file-1',
            courseId: '2025-2026-2151368409',
            title: 'notes.pdf',
            localPath: mixedSeparatorPath,
            updatedAt: '2026-04-12T10:00:00.000',
          ),
        );

        final service = FileStorageWorkspaceService(
          database: db,
          getDocumentsDirectory: () async => documentsDirectory,
        );

        await service.prepare();
        await service.prepare();

        final root = await service.ensureFilesRootDirectory();
        final migratedFile = File(
          '${root.path}${Platform.pathSeparator}土力学 [2025-2026-2151368409]${Platform.pathSeparator}notes.pdf',
        );

        expect(await migratedFile.exists(), isTrue);
        expect(await legacyRoot.exists(), isFalse);
        expect(
          (await db.getFileById('file-1'))?.localFilePath,
          migratedFile.path,
        );
        expect(
          (await db.getCachedAsset('file-1'))?.localPath,
          migratedFile.path,
        );
      },
    );

    test('separates same-name courses by stable course id', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      final documentsDirectory = await Directory.systemTemp.createTemp(
        'learny-duplicate-course-names-',
      );
      addTearDown(() async {
        if (await documentsDirectory.exists()) {
          await documentsDirectory.delete(recursive: true);
        }
      });

      await db.upsertCourse(
        CoursesCompanion.insert(
          id: 'course-a',
          name: '高等数学',
          chineseName: '高等数学',
          courseType: 'student',
          semesterId: '2025-fall',
        ),
      );
      await db.upsertCourse(
        CoursesCompanion.insert(
          id: 'course-b',
          name: '高等数学',
          chineseName: '高等数学',
          courseType: 'student',
          semesterId: '2026-spring',
        ),
      );

      final service = FileStorageWorkspaceService(
        database: db,
        getDocumentsDirectory: () async => documentsDirectory,
      );

      final dirA = await service.ensureCourseDirectory(courseId: 'course-a');
      final dirB = await service.ensureCourseDirectory(courseId: 'course-b');

      expect(dirA.path, endsWith('高等数学 [course-a]'));
      expect(dirB.path, endsWith('高等数学 [course-b]'));
      expect(dirB.path, isNot(dirA.path));
    });

    test(
      'migrates a cache record out of a shared course-name directory',
      () async {
        final db = AppDatabase(NativeDatabase.memory());
        addTearDown(db.close);

        final documentsDirectory = await Directory.systemTemp.createTemp(
          'learny-course-alias-merge-',
        );
        addTearDown(() async {
          if (await documentsDirectory.exists()) {
            await documentsDirectory.delete(recursive: true);
          }
        });

        await db.upsertCourse(
          CoursesCompanion.insert(
            id: 'course-a',
            name: '生物化学基础实验',
            chineseName: '生物化学基础实验',
            courseType: 'student',
            semesterId: '2025-2026-1',
          ),
        );
        await db.upsertCourse(
          CoursesCompanion.insert(
            id: 'course-b',
            name: '生物化学基础实验',
            chineseName: '生物化学基础实验',
            courseType: 'student',
            semesterId: '2025-2026-2',
          ),
        );

        final primaryRoot = Directory(
          '${documentsDirectory.path}${Platform.pathSeparator}LearnY Files',
        );
        final legacyNamedDir = Directory(
          '${primaryRoot.path}${Platform.pathSeparator}生物化学基础实验',
        );
        await legacyNamedDir.create(recursive: true);
        final legacyFile = File(
          '${legacyNamedDir.path}${Platform.pathSeparator}report.pdf',
        );
        await legacyFile.writeAsString('report');

        await db.upsertFile(
          CourseFilesCompanion.insert(
            id: 'file-1',
            courseId: 'course-b',
            fileId: 'remote-1',
            title: 'report.pdf',
            uploadTime: '2026-04-12 10:00:00',
            downloadUrl: 'https://example.com/report.pdf',
            previewUrl: 'https://example.com/report.pdf/preview',
            localDownloadState: const Value('downloaded'),
            localFilePath: Value(legacyFile.path),
          ),
        );

        final service = FileStorageWorkspaceService(
          database: db,
          getDocumentsDirectory: () async => documentsDirectory,
        );

        final targetDir = await service.ensureCourseDirectory(
          courseId: 'course-b',
        );

        final migratedFile = File(
          '${targetDir.path}${Platform.pathSeparator}report.pdf',
        );

        expect(targetDir.path, isNot(legacyNamedDir.path));
        expect(targetDir.path, endsWith('生物化学基础实验 [course-b]'));
        expect(await migratedFile.readAsString(), 'report');
        expect(await legacyFile.exists(), isTrue);
        expect(
          (await db.getFileById('file-1'))?.localFilePath,
          migratedFile.path,
        );
      },
    );

    test(
      'merges legacy files into an existing LearnY workspace without blocking old users',
      () async {
        final db = AppDatabase(NativeDatabase.memory());
        addTearDown(db.close);

        final documentsDirectory = await Directory.systemTemp.createTemp(
          'learny-existing-root-workspace-',
        );
        addTearDown(() async {
          if (await documentsDirectory.exists()) {
            await documentsDirectory.delete(recursive: true);
          }
        });

        await db.upsertCourse(
          CoursesCompanion.insert(
            id: 'course-1',
            name: '土力学',
            chineseName: '土力学',
            courseType: 'student',
            semesterId: '2026-spring',
          ),
        );

        final legacyRoot = Directory(
          '${documentsDirectory.path}${Platform.pathSeparator}learnx_files',
        );
        final legacyCourseDir = Directory(
          '${legacyRoot.path}${Platform.pathSeparator}course-1',
        );
        await legacyCourseDir.create(recursive: true);
        final legacyFile = File(
          '${legacyCourseDir.path}${Platform.pathSeparator}legacy.pdf',
        );
        await legacyFile.writeAsString('legacy');

        final primaryRoot = Directory(
          '${documentsDirectory.path}${Platform.pathSeparator}LearnY Files',
        );
        final primaryCourseDir = Directory(
          '${primaryRoot.path}${Platform.pathSeparator}土力学 [course-1]',
        );
        await primaryCourseDir.create(recursive: true);
        final primaryFile = File(
          '${primaryCourseDir.path}${Platform.pathSeparator}legacy.pdf',
        );
        await primaryFile.writeAsString('fresh');

        await db.upsertFile(
          CourseFilesCompanion.insert(
            id: 'file-1',
            courseId: 'course-1',
            fileId: 'remote-1',
            title: 'legacy.pdf',
            uploadTime: '2026-04-12 10:00:00',
            downloadUrl: 'https://example.com/legacy.pdf',
            previewUrl: 'https://example.com/legacy.pdf/preview',
            localDownloadState: const Value('downloaded'),
            localFilePath: Value(legacyFile.path),
          ),
        );

        final service = FileStorageWorkspaceService(
          database: db,
          getDocumentsDirectory: () async => documentsDirectory,
        );

        final root = await service.ensureFilesRootDirectory();
        final migratedLegacyFile = File(
          '${root.path}${Platform.pathSeparator}土力学 [course-1]${Platform.pathSeparator}legacy (2).pdf',
        );

        expect(await migratedLegacyFile.readAsString(), 'legacy');
        expect(await primaryFile.readAsString(), 'fresh');
        expect(await legacyRoot.exists(), isFalse);
        expect(
          (await db.getFileById('file-1'))?.localFilePath,
          migratedLegacyFile.path,
        );
      },
    );

    test('finds an unused path and reuses a registered file', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final directory = await Directory.systemTemp.createTemp('learny-path-');
      addTearDown(() => directory.delete(recursive: true));
      final service = FileStorageWorkspaceService(database: db);
      final basePath = p.join(directory.path, 'notes.pdf');
      final secondPath = p.join(directory.path, 'notes (2).pdf');

      expect(
        await service.availableFilePath(
          directory: directory,
          fileName: 'notes.pdf',
        ),
        basePath,
      );
      await Directory(basePath).create();
      await File(secondPath).writeAsString('registered');
      expect(
        await service.availableFilePath(
          directory: directory,
          fileName: 'notes.pdf',
          ownedPath: basePath,
        ),
        p.join(directory.path, 'notes (3).pdf'),
      );
      expect(
        await service.availableFilePath(
          directory: directory,
          fileName: 'notes.pdf',
          ownedPath: Platform.isWindows ? secondPath.toUpperCase() : secondPath,
        ),
        secondPath,
      );
    });

    test(
      'migrates linked legacy rows once and preserves a same-name file',
      () async {
        final db = AppDatabase(NativeDatabase.memory());
        addTearDown(db.close);
        final documents = await Directory.systemTemp.createTemp(
          'learny-filenames-',
        );
        addTearDown(() => documents.delete(recursive: true));
        FileStorageWorkspaceService service() => FileStorageWorkspaceService(
          database: db,
          getDocumentsDirectory: () async => documents,
        );
        await db.upsertCourse(
          CoursesCompanion.insert(
            id: 'course-1',
            name: '土力学',
            chineseName: '土力学',
            courseType: 'student',
            semesterId: '2026-spring',
          ),
        );
        final courseDirectory = Directory(
          p.join(documents.path, 'LearnY Files', '土力学 [course-1]'),
        );
        await courseDirectory.create(recursive: true);
        final legacy = await File(
          p.join(courseDirectory.path, '讲义 [cache%3Afile-1].pdf'),
        ).writeAsString('downloaded');
        final modified = DateTime(2026, 1, 2, 3, 4, 5);
        await legacy.setLastModified(modified);
        final userFile = await File(
          p.join(courseDirectory.path, '讲义.pdf'),
        ).writeAsString('user file');
        await db.upsertFile(
          CourseFilesCompanion.insert(
            id: 'file-1',
            courseId: 'course-1',
            fileId: 'remote-1',
            title: '讲义.pdf',
            uploadTime: '2026-04-12 10:00:00',
            downloadUrl: 'https://example.com/notes.pdf',
            previewUrl: 'https://example.com/notes.pdf/preview',
            localDownloadState: const Value('downloaded'),
            localFilePath: Value(legacy.path),
          ),
        );
        await db.upsertCachedAsset(
          CachedAssetsCompanion.insert(
            assetKey: 'cache:file-1',
            courseId: 'course-1',
            title: '讲义.pdf',
            localPath: legacy.path,
            persistedFileId: const Value('file-1'),
            updatedAt: '2026-04-12T10:00:00.000',
          ),
        );

        await service().prepare();

        final migratedFile = File(p.join(courseDirectory.path, '讲义 (2).pdf'));
        expect(await migratedFile.readAsString(), 'downloaded');
        expect(await migratedFile.lastModified(), modified);
        expect(await userFile.readAsString(), 'user file');
        expect(await legacy.exists(), isFalse);
        expect(
          (await db.getFileById('file-1'))?.localFilePath,
          migratedFile.path,
        );
        expect(
          (await db.getCachedAsset('cache:file-1'))?.localPath,
          migratedFile.path,
        );

        await userFile.delete();
        await service().prepare();

        expect(await userFile.exists(), isFalse);
        expect(
          (await db.getFileById('file-1'))?.localFilePath,
          migratedFile.path,
        );
        expect(
          (await db.getCachedAsset('cache:file-1'))?.localPath,
          migratedFile.path,
        );
      },
    );
  });
}
