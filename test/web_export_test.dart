import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:file_stalker/domain/models/game.dart';
import 'package:file_stalker/persistence/database_helper.dart';
import 'package:file_stalker/persistence/game_dao.dart';
import 'package:file_stalker/persistence/repository_dao.dart';
import 'package:file_stalker/persistence/repository_layout.dart';
import 'package:file_stalker/services/dart_viewer_registry.dart';
import 'package:file_stalker/services/game_library_service.dart';
import 'package:file_stalker/services/lua_viewer_service.dart';
import 'package:file_stalker/services/previewer_plugin_registry.dart';
import 'package:file_stalker/services/steam_discovery_service.dart';
import 'package:file_stalker/services/version_engine.dart';
import 'package:file_stalker/services/web_export_service.dart';

void main() {
  late Directory tempRoot;
  late Directory appDataDir;
  late Directory gameDir;
  late Directory outParent;
  late DatabaseHelper dbHelper;
  late GameDao gameDao;
  late RepositoryDao repoDao;
  late RepositoryLayout layout;
  late VersionEngine engine;
  late GameLibraryService libraryService;
  late WebExportService webExporter;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('web_export_test_');
    appDataDir = Directory(p.join(tempRoot.path, 'app_data'));
    gameDir = Directory(p.join(tempRoot.path, 'game'));
    outParent = Directory(p.join(tempRoot.path, 'web_out'));
    await appDataDir.create(recursive: true);
    await gameDir.create(recursive: true);
    await outParent.create(recursive: true);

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
    final registry = PreviewerPluginRegistry(
      luaService: LuaViewerService(layout.viewersDir),
      dartRegistry: DartViewerRegistry(),
    );
    webExporter = WebExportService(layout: layout, pluginRegistry: registry);
  });

  tearDown(() async {
    await dbHelper.close();
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  test('suggestRepoName produces steam-*-web and rom-*-web', () {
    final steamGame = Game(
      id: '1',
      name: 'Elden Ring',
      provider: GameProviderType.steam,
      providerId: '1245620',
      createdAt: DateTime.now().toUtc(),
    );
    expect(WebExportService.suggestRepoName(steamGame), 'steam-elden-ring-web');

    final romGame = Game(
      id: '2',
      name: 'Legend of Zelda',
      provider: GameProviderType.emulator,
      providerId: 'nes-zelda',
      createdAt: DateTime.now().toUtc(),
    );
    expect(
      WebExportService.suggestRepoName(romGame),
      'rom-legend-of-zelda-web',
    );
  });

  test('exports GitHub Pages site with parallel branches and downloads disabled by default', () async {
    final f = File(p.join(gameDir.path, 'save.txt'));
    await f.writeAsString('v1');
    final shot = File(p.join(gameDir.path, 'shot.png'));
    await shot.writeAsBytes([137, 80, 78, 71]);

    final res = await libraryService.addManualGame(
      name: 'Legend of Zelda',
      provider: GameProviderType.emulator,
      initialFilePaths: [f.path, shot.path],
    );
    final repo = res.repository!;

    final snap1 = (await engine.getBranchHistory(repo.id, 'main')).first;
    await engine.setSnapshotTags(
      repositoryId: repo.id,
      snapshotId: snap1.id,
      tags: ['overworld', 'start'],
    );
    await engine.createBranch(
      repositoryId: repo.id,
      branchName: 'speedrun',
      fromSnapshotId: snap1.id,
    );

    final exportRes = await webExporter.exportStaticSite(
      game: res.game,
      repository: repo,
      allBranches: await engine.listBranches(repo.id),
      allSnapshots: await engine.getAllSnapshots(repo.id),
      options: WebExportOptions(
        repoName: 'rom-legend-of-zelda-web',
        outputParentDir: outParent.path,
        includeAllBranches: true,
        // enableDownloads intentionally omitted -> defaults to false
      ),
    );

    expect(exportRes.exportedBranches, 2);
    expect(exportRes.exportedThumbnails, 1);
    expect(exportRes.exportedDownloadFiles, 0);
    expect(await File(p.join(exportRes.outputDir.path, 'index.html')).exists(), isTrue);
    expect(await File(p.join(exportRes.outputDir.path, 'data.json')).exists(), isTrue);
    expect(
      await File(p.join(exportRes.outputDir.path, '.github', 'workflows', 'pages.yml')).exists(),
      isTrue,
    );
    expect(await Directory(p.join(exportRes.outputDir.path, 'downloads')).exists(), isFalse);

    final data = jsonDecode(
      await File(p.join(exportRes.outputDir.path, 'data.json')).readAsString(),
    ) as Map<String, dynamic>;
    expect(data['downloadsEnabled'], isFalse);
    expect((data['snapshots'] as List).first['tags'], ['overworld', 'start']);
  });

  test('exports downloadable snapshot files when enableDownloads is true', () async {
    final f = File(p.join(gameDir.path, 'slot.sav'));
    await f.writeAsString('download-me');

    final res = await libraryService.addManualGame(
      name: 'Elden Ring',
      provider: GameProviderType.steam,
      initialFilePaths: [f.path],
    );
    final repo = res.repository!;

    final exportRes = await webExporter.exportStaticSite(
      game: res.game,
      repository: repo,
      allBranches: await engine.listBranches(repo.id),
      allSnapshots: await engine.getAllSnapshots(repo.id),
      options: WebExportOptions(
        repoName: 'steam-elden-ring-web',
        outputParentDir: outParent.path,
        includeAllBranches: false,
        selectedBranch: 'main',
        enableDownloads: true,
      ),
    );

    expect(exportRes.exportedDownloadFiles, 1);
    expect(await Directory(p.join(exportRes.outputDir.path, 'downloads')).exists(), isTrue);
  });
}
