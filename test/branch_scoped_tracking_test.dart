import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:file_stalker/persistence/database_helper.dart';
import 'package:file_stalker/persistence/game_dao.dart';
import 'package:file_stalker/persistence/repository_dao.dart';
import 'package:file_stalker/persistence/repository_layout.dart';
import 'package:file_stalker/services/game_library_service.dart';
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

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('branch_scoped_test_');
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
  });

  tearDown(() async {
    await dbHelper.close();
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  test('tracks save, config, and controller files independently per branch', () async {
    final saveFile = File(p.join(gameDir.path, 'save.sav'));
    final configFile = File(p.join(gameDir.path, 'config.ini'));
    final ctrlFile = File(p.join(gameDir.path, 'controller.cfg'));
    await saveFile.writeAsString('save-v1');
    await configFile.writeAsString('res=1080p');
    await ctrlFile.writeAsString('btnA=jump');

    final res = await libraryService.addManualGame(name: 'MultiBranchGame');
    final repo = res.repository!;

    await engine.createBranch(repositoryId: repo.id, branchName: 'config');
    await engine.createBranch(repositoryId: repo.id, branchName: 'controller');

    await engine.addTrackingTarget(
      repositoryId: repo.id,
      branchName: 'main',
      path: saveFile.path,
      isDirectory: false,
    );
    await engine.addTrackingTarget(
      repositoryId: repo.id,
      branchName: 'config',
      path: configFile.path,
      isDirectory: false,
    );
    await engine.addTrackingTarget(
      repositoryId: repo.id,
      branchName: 'controller',
      path: ctrlFile.path,
      isDirectory: false,
    );

    // Snapshot each branch directly without switching repo.currentBranch
    final mainSnap = await engine.createSnapshot(
      repositoryId: repo.id,
      branchName: 'main',
      author: 'Tester',
      message: 'Save update',
    );
    final configSnap = await engine.createSnapshot(
      repositoryId: repo.id,
      branchName: 'config',
      author: 'Tester',
      message: 'Config update',
    );
    final ctrlSnap = await engine.createSnapshot(
      repositoryId: repo.id,
      branchName: 'controller',
      author: 'Tester',
      message: 'Controller update',
    );

    expect(mainSnap.branch, 'main');
    expect(mainSnap.fileTree.map((e) => e.fileName).toList(), ['save.sav']);

    expect(configSnap.branch, 'config');
    expect(configSnap.fileTree.map((e) => e.fileName).toList(), ['config.ini']);

    expect(ctrlSnap.branch, 'controller');
    expect(ctrlSnap.fileTree.map((e) => e.fileName).toList(), ['controller.cfg']);

    // Repository active branch remained untouched on 'main'
    expect((await repoDao.getRepositoryById(repo.id))?.currentBranch, 'main');
  });
}
