import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:file_stalker/domain/models/lua_viewer.dart';
import 'package:file_stalker/persistence/database_helper.dart';
import 'package:file_stalker/persistence/game_dao.dart';
import 'package:file_stalker/persistence/repository_dao.dart';
import 'package:file_stalker/persistence/repository_layout.dart';
import 'package:file_stalker/services/dart_viewer_registry.dart';
import 'package:file_stalker/services/export_service.dart';
import 'package:file_stalker/services/file_tracker_service.dart';
import 'package:file_stalker/services/game_library_service.dart';
import 'package:file_stalker/services/lua_viewer_service.dart';
import 'package:file_stalker/services/previewer_plugin_registry.dart';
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
    tempRoot = await Directory.systemTemp.createTemp('share_branch_test_');
    appDataDir = Directory(p.join(tempRoot.path, 'app_data'));
    gameDir = Directory(p.join(tempRoot.path, 'game'));
    await appDataDir.create(recursive: true);
    await gameDir.create(recursive: true);

    layout = RepositoryLayout(appDataDir);
    await layout.ensureRootDirectories();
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

  test('exportWithPattern formats filexx00001..filexx00010 cleanly', () {
    for (var i = 1; i <= 10; i++) {
      final name = ExportService.formatExportFileName(
        pattern: '{filename}{autoincrement:5}',
        originalFileName: 'filexx.sav',
        branch: 'main',
        snapshotShortId: 'abcd1234',
        index: i,
      );
      expect(name, 'filexx${i.toString().padLeft(5, '0')}');
    }

    final withExt = ExportService.formatExportFileName(
      pattern: '{filename}_{branch}_{autoincrement:3}{ext}',
      originalFileName: 'slot.bin',
      branch: 'mod',
      snapshotShortId: 'deadbeef',
      index: 7,
    );
    expect(withExt, 'slot_mod_007.bin');
  });

  test('share bundle export and import restores snapshots, branches, and blobs', () async {
    final saveFile = File(p.join(gameDir.path, 'progress.sav'));
    await saveFile.writeAsString('portable-save-bytes');

    final source = await libraryService.addManualGame(
      name: 'SourceGame',
      initialFilePaths: [saveFile.path],
    );
    final srcRepo = source.repository!;
    final snap = await engine.createSnapshot(
      repositoryId: srcRepo.id,
      author: 'Alice',
      message: 'Shared checkpoint',
    );

    final bundlePath = p.join(tempRoot.path, 'shared.bundle.json');
    await exportService.exportShareBundle(
      scope: 'branch',
      game: source.game,
      repository: srcRepo,
      snapshots: await engine.getBranchHistory(srcRepo.id, 'main'),
      branches: await engine.listBranches(srcRepo.id),
      destinationFilePath: bundlePath,
    );

    // Import into a brand new repository
    final target = await libraryService.addManualGame(name: 'TargetGame');
    final parsed = await exportService.parseAndRestoreShareBundle(
      sourceFilePath: bundlePath,
      targetRepository: target.repository!,
    );

    expect(parsed.scope, 'branch');
    expect(parsed.game.name, 'SourceGame');
    expect(parsed.snapshots.any((s) => s.id == snap.id), isTrue);
    expect(parsed.restoredBlobs, greaterThanOrEqualTo(1));
  });

  test('restore creates named branch when non-HEAD and avoids duplicating same snapshot', () async {
    final saveFile = File(p.join(gameDir.path, 'hero.sav'));
    await saveFile.writeAsString('v1');

    final res = await libraryService.addManualGame(
      name: 'BranchRestoreGame',
      initialFilePaths: [saveFile.path],
    );
    final repo = res.repository!;
    final snap1 = (await engine.getBranchHistory(repo.id, 'main')).first;

    await saveFile.writeAsString('v2');
    await engine.createSnapshot(
      repositoryId: repo.id,
      author: 'Tester',
      message: 'v2',
    );

    // Restore to snap1 with custom branch name
    await engine.restoreSnapshot(
      repositoryId: repo.id,
      snapshotId: snap1.id,
      author: 'Tester',
      confirmOverwrite: true,
      createBranchIfNotHead: true,
      newBranchName: 'redo-run',
    );

    var loadedRepo = await repoDao.getRepositoryById(repo.id);
    expect(loadedRepo?.currentBranch, 'redo-run');

    // Rename the branch manually
    await engine.renameBranch(
      repositoryId: repo.id,
      oldName: 'redo-run',
      newName: 'speedrun-path',
    );
    loadedRepo = await repoDao.getRepositoryById(repo.id);
    expect(loadedRepo?.currentBranch, 'speedrun-path');

    // Create a branch explicitly sitting on snap1, then restore to snap1 again
    await engine.createBranch(
      repositoryId: repo.id,
      branchName: 'snap1-anchor',
      fromSnapshotId: snap1.id,
    );
    final branchCountBefore = (await engine.listBranches(repo.id)).length;
    await engine.restoreSnapshot(
      repositoryId: repo.id,
      snapshotId: snap1.id,
      author: 'Tester',
      confirmOverwrite: true,
      createBranchIfNotHead: true,
      newBranchName: 'should-not-duplicate',
    );
    final branchCountAfter = (await engine.listBranches(repo.id)).length;
    expect(branchCountAfter, branchCountBefore);
    loadedRepo = await repoDao.getRepositoryById(repo.id);
    expect(loadedRepo?.currentBranch, 'snap1-anchor');
  });

  test('FileTrackerService supports per-game pause toggle', () {
    final tracker = FileTrackerService(
      gameDao: gameDao,
      repoDao: repoDao,
      versionEngine: engine,
    );
    expect(tracker.isRepositoryPaused('repo-1'), isFalse);
    tracker.setRepositoryPaused('repo-1', true);
    expect(tracker.isRepositoryPaused('repo-1'), isTrue);
    tracker.setRepositoryPaused('repo-1', false);
    expect(tracker.isRepositoryPaused('repo-1'), isFalse);
  });

  test('PreviewerPluginRegistry unifies Lua and Dart plugins with enable toggle', () async {
    final luaService = LuaViewerService(layout.viewersDir);
    await luaService.ensureInitialized();
    await File(p.join(layout.viewersDir.path, 'zelda.lua')).writeAsString('''
-- @name Zelda Lua
-- @viewer_key custom:zelda
return { title = "From Lua" }
''');

    final dartRegistry = DartViewerRegistry();
    dartRegistry.register(
      DartSnapshotViewer(
        id: 'zelda_dart',
        displayName: 'Zelda Dart',
        viewerKeys: const ['custom:zelda'],
        preview: (input) async => LuaViewerResult(
          scriptFileName: 'zelda.dart',
          matchedKey: input.viewerKey,
          title: 'From Dart',
          engineUsed: 'dart',
        ),
      ),
    );

    final registry = PreviewerPluginRegistry(
      luaService: luaService,
      dartRegistry: dartRegistry,
    );
    final plugins = await registry.listPlugins();
    expect(plugins.any((p) => p.kind == PreviewerPluginKind.lua), isTrue);
    expect(plugins.any((p) => p.kind == PreviewerPluginKind.dart), isTrue);

    final res = await libraryService.addManualGame(name: 'Zelda');
    final game = res.game.copyWith(viewerKey: 'custom:zelda');
    final snap = (await engine.getBranchHistory(res.repository!.id, 'main')).first;

    // Lua runs first when enabled
    var preview = await registry.matchAndRun(game: game, snapshot: snap);
    expect(preview?.title, 'From Lua');

    // Disable Lua plugin -> falls back to Dart plugin!
    registry.setEnabled('lua:zelda.lua', false);
    preview = await registry.matchAndRun(game: game, snapshot: snap);
    expect(preview?.title, 'From Dart');

    // Disable Dart plugin too -> falls back to game cover image when present!
    registry.setEnabled('dart:zelda_dart', false);
    final coverFile = File(p.join(tempRoot.path, 'zelda_cover.png'));
    await coverFile.writeAsBytes([137, 80, 78, 71]);
    final gameWithCover = game.copyWith(coverImagePath: coverFile.path);
    preview = await registry.matchAndRun(game: gameWithCover, snapshot: snap);
    expect(preview?.engineUsed, 'default-cover');
    expect(preview?.thumbnailPath, coverFile.path);
  });
}
