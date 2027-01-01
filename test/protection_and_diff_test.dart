import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:file_stalker/domain/exceptions/vault_exceptions.dart';
import 'package:file_stalker/domain/models/retention_policy.dart';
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
    tempRoot = await Directory.systemTemp.createTemp('prot_diff_test_');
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

  test('pinning protects snapshot from deletion and tags persist', () async {
    final f = File(p.join(gameDir.path, 'save.txt'));
    await f.writeAsString('v1');
    final res = await libraryService.addManualGame(
      name: 'PinGame',
      initialFilePaths: [f.path],
    );
    final repo = res.repository!;

    await f.writeAsString('v2');
    final snap2 = await engine.createSnapshot(
      repositoryId: repo.id,
      author: 'Tester',
      message: 'Before final boss',
    );
    await f.writeAsString('v3');
    await engine.createSnapshot(
      repositoryId: repo.id,
      author: 'Tester',
      message: 'After boss',
    );

    final pinned = await engine.setSnapshotPinned(
      repositoryId: repo.id,
      snapshotId: snap2.id,
      isPinned: true,
    );
    expect(pinned.isPinned, isTrue);

    final tagged = await engine.setSnapshotTags(
      repositoryId: repo.id,
      snapshotId: snap2.id,
      tags: ['Boss', 'backup', 'boss'],
    );
    expect(tagged.tags, ['backup', 'boss']);

    await expectLater(
      () => engine.deleteSnapshot(
        repositoryId: repo.id,
        snapshotId: snap2.id,
      ),
      throwsA(isA<VaultException>()),
    );
  });

  test('retention policy is off by default and preserves pinned/manual snapshots', () async {
    expect(const RetentionPolicy().enabled, isFalse);

    final f = File(p.join(gameDir.path, 'auto.txt'));
    await f.writeAsString('init');
    final res = await libraryService.addManualGame(
      name: 'RetainGame',
      initialFilePaths: [f.path],
    );
    final repo = res.repository!;

    // Create 4 auto-snapshots
    String? pinnedId;
    for (var i = 1; i <= 4; i++) {
      await f.writeAsString('auto-$i');
      final s = await engine.createSnapshot(
        repositoryId: repo.id,
        author: 'Tester',
        message: 'Auto-snapshot $i',
      );
      if (i == 1) {
        pinnedId = s.id;
        await engine.setSnapshotPinned(
          repositoryId: repo.id,
          snapshotId: s.id,
          isPinned: true,
        );
      }
    }

    // Disabled policy deletes nothing
    var out = await engine.applyRetentionPolicy(
      repositoryId: repo.id,
      policy: const RetentionPolicy(enabled: false, keepLastAutoSnapshots: 1),
    );
    expect(out.prunedSnapshots, 0);

    // Enabled policy keeping last 1 auto-snapshot should keep newest auto,
    // HEAD, and the pinned auto-snapshot #1
    out = await engine.applyRetentionPolicy(
      repositoryId: repo.id,
      policy: const RetentionPolicy(
        enabled: true,
        keepLastAutoSnapshots: 1,
        thinAfterDays: 0,
      ),
    );
    expect(await engine.getSnapshot(pinnedId!), isNotNull);
    final stats = await engine.getStorageStats(repo.id);
    expect(stats.pinnedSnapshots, 1);
    expect(stats.totalSnapshots, greaterThanOrEqualTo(3));
  });

  test('diffFileContent returns text line diff and dryRunTrackingRules splits lists', () async {
    final f = File(p.join(gameDir.path, 'config.ini'));
    final tmp = File(p.join(gameDir.path, 'scratch.tmp'));
    await f.writeAsString('difficulty=normal\nsound=on');
    await tmp.writeAsString('ignore');

    final res = await libraryService.addManualGame(
      name: 'DiffGame',
      initialFilePaths: [f.path],
    );
    final repo = res.repository!;
    final s1 = (await engine.getBranchHistory(repo.id, 'main')).first;

    await f.writeAsString('difficulty=hard\nsound=on');
    final s2 = await engine.createSnapshot(
      repositoryId: repo.id,
      author: 'Tester',
      message: 'Hard mode',
    );

    final diffText = await engine.diffFileContent(
      repositoryId: repo.id,
      before: s1.fileTree.first,
      after: s2.fileTree.first,
    );
    expect(diffText, contains('- L1: difficulty=normal'));
    expect(diffText, contains('+ L1: difficulty=hard'));

    final dry = await engine.dryRunTrackingRules(
      directoryPath: gameDir.path,
      excludePatterns: ['*.tmp'],
    );
    expect(dry.included, contains('config.ini'));
    expect(dry.excluded, contains('scratch.tmp'));
  });
}
