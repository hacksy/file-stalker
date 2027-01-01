import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:file_stalker/domain/exceptions/vault_exceptions.dart';
import 'package:file_stalker/domain/models/annotation.dart';
import 'package:file_stalker/domain/models/game.dart';
import 'package:file_stalker/domain/models/game_pattern.dart';
import 'package:file_stalker/domain/models/tracked_file.dart';
import 'package:file_stalker/domain/models/trigger_rule.dart';
import 'package:file_stalker/persistence/database_helper.dart';
import 'package:file_stalker/persistence/game_dao.dart';
import 'package:file_stalker/persistence/repository_dao.dart';
import 'package:file_stalker/persistence/repository_layout.dart';
import 'package:file_stalker/services/export_service.dart';
import 'package:file_stalker/services/game_library_service.dart';
import 'package:file_stalker/services/pattern_matcher.dart';
import 'package:file_stalker/services/steam_discovery_service.dart';
import 'package:file_stalker/services/version_engine.dart';

void main() {
  late Directory tempRoot;
  late Directory appDataDir;
  late Directory gameDir;
  late DatabaseHelper dbHelper;
  late GameDao gameDao;
  late RepositoryDao repoDao;
  late RepositoryLayout layout;
  late VersionEngine engine;
  late GameLibraryService libraryService;
  late ExportService exportService;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('file_stalker_enh_test_');
    appDataDir = Directory(p.join(tempRoot.path, 'app_data'));
    gameDir = Directory(p.join(tempRoot.path, 'game_folder'));
    await appDataDir.create(recursive: true);
    await gameDir.create(recursive: true);

    layout = RepositoryLayout(appDataDir);
    dbHelper = DatabaseHelper(dbPath: layout.databasePath);
    gameDao = GameDao(dbHelper);
    repoDao = RepositoryDao(dbHelper);
    engine = VersionEngine(gameDao: gameDao, repoDao: repoDao, layout: layout);
    libraryService = GameLibraryService(
      gameDao: gameDao,
      repoDao: repoDao,
      layout: layout,
      versionEngine: engine,
      steamDiscovery: SteamDiscoveryService(),
    );
    exportService = ExportService(layout);
  });

  tearDown(() async {
    await dbHelper.close();
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  group('Item 1 & 2: Recursive Folder Tracking & Exclusions', () {
    test('PatternMatcher excludes globs, extensions, folders, and relative paths', () {
      expect(
        PatternMatcher.isExcluded(
          relativePath: 'saves/slot1.tmp',
          patterns: ['*.tmp'],
        ),
        isTrue,
      );
      expect(
        PatternMatcher.isExcluded(
          relativePath: 'cache/shader/compiled.bin',
          patterns: ['cache/'],
        ),
        isTrue,
      );
      expect(
        PatternMatcher.isExcluded(
          relativePath: 'mods/debug/test.log',
          patterns: ['mods/debug/*.log'],
        ),
        isTrue,
      );
      expect(
        PatternMatcher.isExcluded(
          relativePath: 'saves/slot1.sav',
          patterns: ['*.tmp', 'cache/', '*.bak'],
        ),
        isFalse,
      );
    });

    test('recursively indexes folder, skips excluded files, detects add/mod/remove', () async {
      final subDir = Directory(p.join(gameDir.path, 'slot1'));
      final cacheDir = Directory(p.join(gameDir.path, 'cache'));
      await subDir.create(recursive: true);
      await cacheDir.create(recursive: true);

      final keep1 = File(p.join(gameDir.path, 'profile.dat'));
      final keep2 = File(p.join(subDir.path, 'world.sav'));
      final ignoredTmp = File(p.join(gameDir.path, 'temp.tmp'));
      final ignoredCache = File(p.join(cacheDir.path, 'blob.bin'));
      await keep1.writeAsString('profile-v1');
      await keep2.writeAsString('world-v1');
      await ignoredTmp.writeAsString('skip-me');
      await ignoredCache.writeAsString('skip-cache');

      final res = await libraryService.addManualGame(
        name: 'ROM Pack',
        provider: GameProviderType.emulator,
        initialFolderPaths: [gameDir.path],
        initialExcludePatterns: ['*.tmp', 'cache/'],
      );
      final repo = res.repository!;

      var tracked = await repoDao.getTrackedFiles(repo.id);
      expect(tracked.map((f) => f.fileName).toSet(), {'profile.dat', 'world.sav'});

      final snap1 = await engine.createSnapshot(
        repositoryId: repo.id,
        author: 'Tester',
        message: 'Baseline folder snapshot',
      );
      expect(snap1.fileTree.length, 2);

      // Add a new file, modify an existing file, and delete world.sav
      final added = File(p.join(subDir.path, 'extra.sav'));
      await added.writeAsString('extra-v1');
      await keep1.writeAsString('profile-v2');
      await keep2.delete();

      tracked = await engine.rescanTrackingTargets(repo.id);
      final byName = {for (final f in tracked) f.fileName: f};
      expect(byName['extra.sav']?.status, TrackedFileStatus.newFile);
      expect(byName['profile.dat']?.status, TrackedFileStatus.modified);
      expect(byName['world.sav']?.status, TrackedFileStatus.missing);
    });
  });

  group('Item 3: Editable Tracking Configuration', () {
    test('updates exclusions and re-indexes without corrupting snapshot history', () async {
      final f1 = File(p.join(gameDir.path, 'save.dat'));
      final f2 = File(p.join(gameDir.path, 'debug.log'));
      await f1.writeAsString('save-v1');
      await f2.writeAsString('log-v1');

      final res = await libraryService.addManualGame(
        name: 'Editable Game',
        provider: GameProviderType.gog,
      );
      final repo = res.repository!;

      final target = await engine.addTrackingTarget(
        repositoryId: repo.id,
        path: gameDir.path,
        isDirectory: true,
        excludePatterns: [],
      );
      expect((await repoDao.getTrackedFiles(repo.id)).length, 2);

      final snapBefore = await engine.createSnapshot(
        repositoryId: repo.id,
        author: 'Tester',
        message: 'Before editing rules',
      );
      expect(snapBefore.fileTree.length, 2);

      // Now exclude *.log and re-index
      await engine.updateTrackingTarget(
        repositoryId: repo.id,
        targetId: target.id,
        excludePatterns: ['*.log'],
      );
      final trackedAfter = await repoDao.getTrackedFiles(repo.id);
      expect(trackedAfter.map((f) => f.fileName).toList(), ['save.dat']);

      // Existing snapshot history stays completely intact
      final loadedSnap = await engine.getSnapshot(snapBefore.id);
      expect(loadedSnap?.fileTree.length, 2);
    });
  });

  group('Item 4: Non-Steam Sources', () {
    test('creates emulator/GOG/Epic/itch games with auto-detected cover image', () async {
      final cover = File(p.join(gameDir.path, 'cover.png'));
      await cover.writeAsBytes([1, 2, 3, 4]);

      final res = await libraryService.addManualGame(
        name: 'Super Metroid',
        provider: GameProviderType.emulator,
        platform: GamePlatform.macos,
        installDir: gameDir.path,
      );

      expect(res.game.provider, GameProviderType.emulator);
      expect(res.game.platform, GamePlatform.macos);
      expect(res.game.coverImagePath, cover.path);
    });
  });

  group('Item 5: Editable Snapshot Annotations', () {
    test('updates annotation and message in SQLite and JSON mirror', () async {
      final f1 = File(p.join(gameDir.path, 'hero.sav'));
      await f1.writeAsString('lvl-1');

      final res = await libraryService.addManualGame(
        name: 'RPG',
        initialFilePaths: [f1.path],
      );
      final repo = res.repository!;
      final snap = await engine.createSnapshot(
        repositoryId: repo.id,
        author: 'Tester',
        message: 'Old message',
        annotationDescription: 'Old note',
      );

      final updated = await engine.updateSnapshotAnnotation(
        repositoryId: repo.id,
        snapshotId: snap.id,
        message: 'Before final boss',
        description: 'Updated detailed note',
        operationType: OperationType.manualEdit,
      );

      expect(updated.message, 'Before final boss');
      expect(updated.annotation?.description, 'Updated detailed note');
      expect(updated.annotation?.operationType, OperationType.manualEdit);

      final annFile = File(
        p.join(layout.annotationsDir(repo.gameReference).path, '${updated.annotation!.id}.json'),
      );
      expect(await annFile.exists(), isTrue);
      final json = jsonDecode(await annFile.readAsString()) as Map<String, dynamic>;
      expect(json['description'], 'Updated detailed note');
    });
  });

  group('Item 6: Delete Intermediate Snapshots', () {
    test('blocks origin deletion, reparents children, and GCs unreferenced blobs', () async {
      final f1 = File(p.join(gameDir.path, 'slot.sav'));
      await f1.writeAsString('v1');
      final res = await libraryService.addManualGame(
        name: 'PruneTest',
        initialFilePaths: [f1.path],
      );
      final repo = res.repository!;

      await expectLater(
        () => engine.deleteSnapshot(
          repositoryId: repo.id,
          snapshotId: repo.originSnapshotId,
        ),
        throwsA(isA<VaultException>()),
      );

      await f1.writeAsString('v2-intermediate-unique');
      final snap2 = await engine.createSnapshot(
        repositoryId: repo.id,
        author: 'Tester',
        message: 'Intermediate',
      );

      await f1.writeAsString('v3-latest');
      final snap3 = await engine.createSnapshot(
        repositoryId: repo.id,
        author: 'Tester',
        message: 'Latest',
      );
      expect(snap3.parentId, snap2.id);

      // Deleting HEAD without confirm flag fails
      await expectLater(
        () => engine.deleteSnapshot(
          repositoryId: repo.id,
          snapshotId: snap3.id,
        ),
        throwsA(isA<VaultException>()),
      );

      // Delete intermediate snap2 with GC
      final result = await engine.deleteSnapshot(
        repositoryId: repo.id,
        snapshotId: snap2.id,
        gcUnreferencedObjects: true,
      );
      expect(result.reparentedChildren, 1);
      expect(result.deletedObjects, 1);

      final reloadedSnap3 = await engine.getSnapshot(snap3.id);
      expect(reloadedSnap3?.parentId, isNot(snap2.id));
      expect((await engine.verifyRepositoryIntegrity(repo.id)).isValid, isTrue);
    });
  });

  group('Item 7: Trigger Rules (Default 10s Minimum Interval)', () {
    test('enforces default 10 second minimum interval rule', () {
      final rule = TriggerRule.defaultMinInterval();
      expect(rule.seconds, 10);
      expect(rule.duration, const Duration(seconds: 10));

      final t0 = DateTime.utc(2027, 1, 1, 12, 0, 0);
      expect(rule.allowsSnapshot(lastSnapshotAt: null, now: t0), isTrue);
      expect(
        rule.allowsSnapshot(
          lastSnapshotAt: t0,
          now: t0.add(const Duration(seconds: 5)),
        ),
        isFalse,
      );
      expect(
        rule.allowsSnapshot(
          lastSnapshotAt: t0,
          now: t0.add(const Duration(seconds: 10)),
        ),
        isTrue,
      );
    });

    test('persists trigger rule in SQLite', () async {
      final rule = TriggerRule.defaultMinInterval(seconds: 15);
      await repoDao.upsertTriggerRule(rule);
      final loaded = await repoDao.getTriggerRules();
      expect(loaded.length, 1);
      expect(loaded.first.seconds, 15);
    });
  });

  group('Item 8: Internal Game Pattern Definitions', () {
    test('seeds built-in patterns, resolves templates, and detects local folder', () async {
      await repoDao.seedBuiltInGamePatterns();
      final all = await repoDao.getAllGamePatterns();
      expect(all, isNotEmpty);

      // Verify cross-platform built-in patterns exist for Windows, macOS, Linux, and Android
      expect(all.any((p) => p.matchesPlatform('windows')), isTrue);
      expect(all.any((p) => p.matchesPlatform('macos')), isTrue);
      expect(all.any((p) => p.matchesPlatform('linux')), isTrue);
      expect(all.any((p) => p.matchesPlatform('android')), isTrue);
      expect(GamePlatform.fromId('android'), GamePlatform.android);

      final resolved = PatternMatcher.resolvePathTemplate(
        r'%APPDATA%\EldenRing',
        environment: {'APPDATA': r'C:\Users\Test\AppData\Roaming'},
      );
      expect(resolved, contains('EldenRing'));

      final custom = GamePatternDefinition(
        id: 'custom_test_game',
        gameName: 'Test Local Game',
        provider: GameProviderType.standalone,
        platformTags: [PatternMatcher.currentPlatformTag],
        pathTemplate: gameDir.path,
        isDirectory: true,
        excludePatterns: ['*.tmp'],
      );
      await repoDao.upsertGamePattern(custom);
      final eval = await PatternMatcher.evaluatePattern(custom);
      expect(eval.exists, isTrue);
    });
  });

  group('Item 9: Branching for Divergent Directories', () {
    test('stores and updates mapped targetDir and description per branch', () async {
      final altDir = Directory(p.join(tempRoot.path, 'modded_saves'));
      await altDir.create(recursive: true);

      final res = await libraryService.addManualGame(name: 'BranchTest');
      final repo = res.repository!;

      final branch = await engine.createBranch(
        repositoryId: repo.id,
        branchName: 'modded',
        targetDir: altDir.path,
        description: 'Modded install directory',
      );
      expect(branch.targetDir, p.normalize(altDir.path));
      expect(branch.description, 'Modded install directory');

      final updated = await engine.updateBranchMetadata(
        repositoryId: repo.id,
        branchName: 'modded',
        description: 'Updated mod pack dir',
      );
      expect(updated.description, 'Updated mod pack dir');

      final loaded = await repoDao.getBranch(repo.id, 'modded');
      expect(loaded?.targetDir, p.normalize(altDir.path));
    });

    test('remaps directory target scan to active branch targetDir', () async {
      final mainFile = File(p.join(gameDir.path, 'save.dat'));
      await mainFile.writeAsString('main-save');

      final altDir = Directory(p.join(tempRoot.path, 'alt_branch_saves'));
      await altDir.create(recursive: true);
      final altFile = File(p.join(altDir.path, 'alt_only.dat'));
      await altFile.writeAsString('alt-save');

      final res = await libraryService.addManualGame(
        name: 'DivergentDirTest',
        initialFolderPaths: [gameDir.path],
      );
      final repo = res.repository!;

      expect(
        (await repoDao.getTrackedFiles(repo.id)).map((f) => f.fileName).toList(),
        ['save.dat'],
      );

      await engine.createBranch(
        repositoryId: repo.id,
        branchName: 'alt',
        targetDir: altDir.path,
      );
      await engine.switchBranch(
        repositoryId: repo.id,
        targetBranchName: 'alt',
        confirmOverwrite: true,
      );

      final altTracked = await repoDao.getTrackedFiles(repo.id);
      expect(altTracked.map((f) => f.fileName).toList(), ['alt_only.dat']);
    });
  });

  group('Item 11: Export & Import', () {
    test('exports history JSON, snapshot files, and game patterns JSON', () async {
      final f1 = File(p.join(gameDir.path, 'slot1.sav'));
      await f1.writeAsString('export-payload-123');
      final res = await libraryService.addManualGame(
        name: 'ExportGame',
        initialFilePaths: [f1.path],
      );
      final repo = res.repository!;
      final snap = await engine.createSnapshot(
        repositoryId: repo.id,
        author: 'Tester',
        message: 'Ready to export',
      );

      final historyPath = p.join(tempRoot.path, 'exports', 'history.json');
      await exportService.exportHistoryJson(
        game: res.game,
        repository: repo,
        snapshots: await engine.getAllSnapshots(repo.id),
        destinationFilePath: historyPath,
      );
      expect(await File(historyPath).exists(), isTrue);

      final outDir = p.join(tempRoot.path, 'exports', 'files');
      final exportedCount = await exportService.exportSnapshotFiles(
        repository: repo,
        snapshot: snap,
        destinationDirPath: outDir,
      );
      expect(exportedCount, 1);
      expect(
        await File(p.join(outDir, 'slot1.sav')).readAsString(),
        'export-payload-123',
      );

      final patternsPath = p.join(tempRoot.path, 'exports', 'patterns.json');
      await exportService.exportGamePatternsJson(
        patterns: GamePatternDefinition.builtInPatterns,
        destinationFilePath: patternsPath,
      );
      final imported = await exportService.importGamePatternsJson(patternsPath);
      expect(imported.length, GamePatternDefinition.builtInPatterns.length);
    });

    test('preserves nested subdirectory structure when exporting duplicate filenames', () async {
      final slotA = Directory(p.join(gameDir.path, 'slotA'));
      final slotB = Directory(p.join(gameDir.path, 'slotB'));
      await slotA.create(recursive: true);
      await slotB.create(recursive: true);

      await File(p.join(slotA.path, 'data.sav')).writeAsString('from-A');
      await File(p.join(slotB.path, 'data.sav')).writeAsString('from-B');

      final res = await libraryService.addManualGame(
        name: 'NestedExportGame',
        initialFolderPaths: [gameDir.path],
      );
      final repo = res.repository!;
      final snap = await engine.createSnapshot(
        repositoryId: repo.id,
        author: 'Tester',
        message: 'Two slots with same filename',
      );

      final outDir = p.join(tempRoot.path, 'nested_export');
      final count = await exportService.exportSnapshotFiles(
        repository: repo,
        snapshot: snap,
        destinationDirPath: outDir,
      );
      expect(count, 2);
      expect(
        await File(p.join(outDir, 'slotA', 'data.sav')).readAsString(),
        'from-A',
      );
      expect(
        await File(p.join(outDir, 'slotB', 'data.sav')).readAsString(),
        'from-B',
      );
    });
  });
}
