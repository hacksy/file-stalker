import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:file_stalker/domain/models/game.dart';
import 'package:file_stalker/persistence/database_helper.dart';
import 'package:file_stalker/persistence/game_dao.dart';
import 'package:file_stalker/persistence/repository_dao.dart';
import 'package:file_stalker/persistence/repository_layout.dart';
import 'package:file_stalker/services/save_database_importer_service.dart';
import 'package:file_stalker/services/version_engine.dart';

void main() {
  late Directory tempRoot;
  late Directory appDataDir;
  late Directory dbRoot;
  late DatabaseHelper dbHelper;
  late GameDao gameDao;
  late RepositoryDao repoDao;
  late RepositoryLayout layout;
  late VersionEngine engine;
  late SaveDatabaseImporterService importer;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('save_db_import_test_');
    appDataDir = Directory(p.join(tempRoot.path, 'app_data'));
    dbRoot = Directory(p.join(tempRoot.path, 'save_files_database'));
    await appDataDir.create(recursive: true);
    await dbRoot.create(recursive: true);

    layout = RepositoryLayout(appDataDir);
    await layout.ensureRootDirectories();
    dbHelper = DatabaseHelper(dbPath: layout.databasePath);
    gameDao = GameDao(dbHelper);
    repoDao = RepositoryDao(dbHelper);
    engine = VersionEngine(gameDao: gameDao, repoDao: repoDao, layout: layout);
    importer = SaveDatabaseImporterService(
      gameDao: gameDao,
      repoDao: repoDao,
      layout: layout,
      versionEngine: engine,
    );
  });

  tearDown(() async {
    await dbHelper.close();
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  test('parses embedded MD5 hash, save type, and sequence numbers', () {
    final flash = SaveDatabaseImporterService.parseSaveFileName(
      '/x/f',
      "SNK Gals' Fighters (USA, Europe).08922d2bdc6c80d56ddf50836ccad77c.flash.00000002",
    );
    expect(flash.embeddedMd5, '08922d2bdc6c80d56ddf50836ccad77c');
    expect(flash.saveType, 'flash');
    expect(flash.sequence, 2);

    final dkc = SaveDatabaseImporterService.parseSaveFileName(
      '/x/d',
      'Donkey Kong Country (USA) (Rev 1).sav.00.001',
    );
    expect(dkc.saveType, 'sav');
    expect(dkc.sequence, 1);
  });

  test('scans and imports <System>/<Game> structure with branches, tags, and md5 viewerKey', () async {
    // Build synthetic structure matching user's save_files_database
    await File(p.join(dbRoot.path, 'README.md')).writeAsString('ignore');

    final ngpcGame = Directory(
      p.join(dbRoot.path, 'Neo Geo Pocket Color', "SNK Gals' Fighters (USA, Europe)"),
    );
    await ngpcGame.create(recursive: true);
    await File(p.join(ngpcGame.path, '.DS_Store')).writeAsString('junk');
    await File(
      p.join(
        ngpcGame.path,
        "SNK Gals' Fighters (USA, Europe).08922d2bdc6c80d56ddf50836ccad77c.flash.00000001",
      ),
    ).writeAsString('flash-v1');
    await File(
      p.join(
        ngpcGame.path,
        "SNK Gals' Fighters (USA, Europe).08922d2bdc6c80d56ddf50836ccad77c.flash.00000002",
      ),
    ).writeAsString('flash-v2');

    final snesGame = Directory(
      p.join(dbRoot.path, 'Nintendo - Super Nintendo Entertainment System', 'Arcana (USA)'),
    );
    await snesGame.create(recursive: true);
    await File(p.join(snesGame.path, 'Arcana (USA).sav.00001')).writeAsString('sav-1');
    await File(p.join(snesGame.path, 'Arcana (USA).srm.0000001')).writeAsString('srm-1');

    final discovered = await importer.scanRoot(dbRoot.path);
    expect(discovered.length, 2);

    final result = await importer.importGames(
      discovered,
      options: const DatabaseImportOptions(
        branchPerSaveType: true,
        extraTags: ['archive'],
        author: 'Tester',
      ),
    );
    expect(result.importedGames, 2);
    expect(result.importedSnapshots, 4);

    final games = await gameDao.getAllGames();
    final snk = games.firstWhere((g) => g.name.contains('SNK'));
    expect(snk.provider, GameProviderType.manual);

    // Sequential incrementing files normalize to the SAME logical filename so
    // snapshot 1 -> snapshot 2 diffs as a clean modification.
    final snkRepo = (await repoDao.getRepositoryByGameId(snk.id))!;
    final snkHistory = await engine.getBranchHistory(snkRepo.id, 'main');
    expect(
      snkHistory.first.fileTree.first.fileName,
      "SNK Gals' Fighters (USA, Europe).08922d2bdc6c80d56ddf50836ccad77c.flash",
    );
    expect(
      snkHistory[0].fileTree.first.relativeId,
      snkHistory[1].fileTree.first.relativeId,
    );
    final diff = engine.diffSnapshots(snkHistory[1], snkHistory[0]);
    expect(diff.modified.length, 1);
    expect(diff.added, isEmpty);
    expect(diff.removed, isEmpty);

    final arcana = games.firstWhere((g) => g.name == 'Arcana (USA)');
    final arcanaRepo = (await repoDao.getRepositoryByGameId(arcana.id))!;
    final branches = await engine.listBranches(arcanaRepo.id);
    expect(branches.map((b) => b.name).toSet(), containsAll(['sav', 'srm']));

    // Imported archive games must have zero tracked files and zero tracking targets
    expect(await repoDao.getTrackedFiles(snkRepo.id), isEmpty);
    expect(await repoDao.getTrackingTargets(snkRepo.id), isEmpty);
    expect(await repoDao.getTrackedFiles(arcanaRepo.id), isEmpty);
    expect(await repoDao.getTrackingTargets(arcanaRepo.id), isEmpty);

    // Running import again skips already-imported games cleanly
    final second = await importer.importGames(discovered);
    expect(second.importedGames, 0);
    expect(second.skippedGames, 2);
  });
}
