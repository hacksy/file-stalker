import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:file_stalker/domain/models/game.dart';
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
    tempRoot = await Directory.systemTemp.createTemp('steam_migrate_test_');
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

  test('migrates manual game to Steam while preserving repository history', () async {
    final saveFile = File(p.join(gameDir.path, 'reventure.sav'));
    await saveFile.writeAsString('ending-42');

    final added = await libraryService.addManualGame(
      name: 'Reventure',
      provider: GameProviderType.manual,
      initialFilePaths: [saveFile.path],
    );
    final repo = added.repository!;
    await engine.createSnapshot(
      repositoryId: repo.id,
      author: 'Player',
      message: 'Ending 42 unlocked',
    );
    final historyBefore = await engine.getBranchHistory(repo.id, 'main');

    final migrated = await libraryService.migrateGameToSteam(
      game: added.game,
      steamAppId: '900270',
      fetchCover: false,
    );

    expect(migrated.provider, GameProviderType.steam);
    expect(migrated.providerId, '900270');
    expect(migrated.viewerKey, 'steam:900270');

    // Persisted in SQLite
    final reloaded = await gameDao.getGameById(added.game.id);
    expect(reloaded?.provider, GameProviderType.steam);
    expect(reloaded?.providerId, '900270');
    expect(reloaded?.viewerKey, 'steam:900270');

    // Repository history completely preserved
    final historyAfter = await engine.getBranchHistory(repo.id, 'main');
    expect(historyAfter.length, historyBefore.length);
    expect(historyAfter.first.id, historyBefore.first.id);
  });
}
