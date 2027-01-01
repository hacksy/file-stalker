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
  late DatabaseHelper dbHelper;
  late GameDao gameDao;
  late RepositoryDao repoDao;
  late RepositoryLayout layout;
  late VersionEngine engine;
  late GameLibraryService libraryService;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('game_tags_test_');
    appDataDir = Directory(p.join(tempRoot.path, 'app_data'));
    await appDataDir.create(recursive: true);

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

  test('normalizes, deduplicates, sorts, and persists game library tags', () async {
    final added = await libraryService.addManualGame(name: 'Chrono Trigger');

    final updated = await libraryService.updateGameTags(
      added.game,
      [' SNES ', 'rpg', 'RPG', '', 'Favorite'],
    );
    expect(updated.tags, ['favorite', 'rpg', 'snes']);

    final reloaded = await gameDao.getGameById(added.game.id);
    expect(reloaded?.tags, ['favorite', 'rpg', 'snes']);

    final cleared = await libraryService.updateGameTags(updated, []);
    expect(cleared.tags, isEmpty);
  });
}
