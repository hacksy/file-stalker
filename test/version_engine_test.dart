import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:file_stalker/domain/exceptions/vault_exceptions.dart';
import 'package:file_stalker/domain/models/annotation.dart';
import 'package:file_stalker/domain/models/game.dart';
import 'package:file_stalker/persistence/database_helper.dart';
import 'package:file_stalker/persistence/game_dao.dart';
import 'package:file_stalker/persistence/repository_dao.dart';
import 'package:file_stalker/persistence/repository_layout.dart';
import 'package:file_stalker/services/version_engine.dart';

void main() {
  late Directory tempRoot;
  late Directory appDataDir;
  late Directory saveDir;
  late DatabaseHelper dbHelper;
  late GameDao gameDao;
  late RepositoryDao repoDao;
  late RepositoryLayout layout;
  late VersionEngine engine;

  Game makeTestGame({String id = 'game-1', String name = 'Elden Ring'}) {
    return Game(
      id: id,
      name: name,
      provider: GameProviderType.steam,
      providerId: '1245620',
      platform: GamePlatform.windows,
      createdAt: DateTime.now().toUtc(),
    );
  }

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('file_stalker_test_');
    appDataDir = Directory(p.join(tempRoot.path, 'app_data'));
    saveDir = Directory(p.join(tempRoot.path, 'game_saves'));
    await appDataDir.create(recursive: true);
    await saveDir.create(recursive: true);

    layout = RepositoryLayout(appDataDir);
    dbHelper = DatabaseHelper(dbPath: layout.databasePath);
    gameDao = GameDao(dbHelper);
    repoDao = RepositoryDao(dbHelper);
    engine = VersionEngine(
      gameDao: gameDao,
      repoDao: repoDao,
      layout: layout,
    );
  });

  tearDown(() async {
    await dbHelper.close();
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  test('initializes repository with vault-origin, main branch, and initial snapshot', () async {
    final saveFile = File(p.join(saveDir.path, 'ER0000.sl2'));
    final binaryBytes = Uint8List.fromList([0x00, 0xFF, 0x42, 0x13, 0x37, 0x99]);
    await saveFile.writeAsBytes(binaryBytes);

    final game = makeTestGame();
    await gameDao.insertGame(game);

    final result = await engine.initializeRepository(
      game: game,
      initialFilePaths: [saveFile.path],
      author: 'Tester',
    );

    final repo = result.repository;
    final initialSnap = result.initialSnapshot;

    expect(repo.currentBranch, 'main');
    expect(repo.originSnapshotId.length, 64); // SHA-256 hex
    expect(initialSnap.parentId, repo.originSnapshotId);
    expect(initialSnap.id.length, 64);
    expect(initialSnap.branch, 'main');
    expect(initialSnap.fileTree.length, 1);
    expect(initialSnap.annotation?.operationType, OperationType.initial);

    // Verify vault-origin exists and has no parent
    final origin = await engine.getSnapshot(repo.originSnapshotId);
    expect(origin, isNotNull);
    expect(origin!.isOrigin, isTrue);
    expect(origin.parentId, isNull);

    // Verify binary content preserved in object store
    final objectStore = layout.objectStoreFor(repo.gameReference);
    final storedBytes =
        await objectStore.readObjectBytes(initialSnap.fileTree.first.sha256Hash);
    expect(storedBytes, equals(binaryBytes));
  });

  test('content-addressed deduplication and deleted/new files in snapshots', () async {
    final fileA = File(p.join(saveDir.path, 'slot1.sav'));
    final fileB = File(p.join(saveDir.path, 'slot2.sav'));
    await fileA.writeAsString('save-content-v1');

    final game = makeTestGame();
    await gameDao.insertGame(game);
    final init = await engine.initializeRepository(
      game: game,
      initialFilePaths: [fileA.path],
    );
    final repo = init.repository;

    // Add fileB and take snapshot 2
    await fileB.writeAsString('save-content-v1'); // identical content to fileA!
    await engine.addTrackedFile(repo.id, fileB.path);
    final snap2 = await engine.createSnapshot(
      repositoryId: repo.id,
      author: 'Tester',
      message: 'Added slot2',
    );
    expect(snap2.fileTree.length, 2);
    expect(
      snap2.fileTree[0].sha256Hash,
      equals(snap2.fileTree[1].sha256Hash),
    );

    // Verify integrity reports only 1 unique object for identical content
    final report = await engine.verifyRepositoryIntegrity(repo.id);
    expect(report.isValid, isTrue);
    expect(report.totalUniqueObjects, 1);

    // Delete fileA and take snapshot 3
    await fileA.delete();
    final snap3 = await engine.createSnapshot(
      repositoryId: repo.id,
      author: 'Tester',
      message: 'Deleted slot1',
    );
    expect(snap3.fileTree.length, 1);
    expect(snap3.fileTree.first.fileName, 'slot2.sav');

    // Diff snap2 -> snap3 shows slot1.sav removed
    final diff = engine.diffSnapshots(snap2, snap3);
    expect(diff.removed.length, 1);
    expect(diff.removed.first.fileName, 'slot1.sav');
    expect(diff.unchanged.length, 1);
  });

  test('branching, diverging histories, and safe branch switching', () async {
    final saveFile = File(p.join(saveDir.path, 'progress.dat'));
    await saveFile.writeAsString('boss-1-defeated');

    final game = makeTestGame();
    await gameDao.insertGame(game);
    final init = await engine.initializeRepository(
      game: game,
      initialFilePaths: [saveFile.path],
    );
    final repo = init.repository;

    // Create experimental branch from initial snapshot
    await engine.createBranch(
      repositoryId: repo.id,
      branchName: 'experimental',
    );

    // Advance main
    await saveFile.writeAsString('main-ending');
    final mainSnap = await engine.createSnapshot(
      repositoryId: repo.id,
      author: 'Tester',
      message: 'Main ending',
    );
    expect(mainSnap.branch, 'main');

    // Preview switch to experimental -> requires file changes
    final plan = await engine.previewBranchSwitch(repo.id, 'experimental');
    expect(plan.requiresFileChanges, isTrue);

    // Switching without confirmOverwrite must throw
    await expectLater(
      () => engine.switchBranch(
        repositoryId: repo.id,
        targetBranchName: 'experimental',
        confirmOverwrite: false,
      ),
      throwsA(isA<DirtyWorkingStateException>()),
    );

    // Confirming overwrite restores experimental's file state
    final switchedRepo = await engine.switchBranch(
      repositoryId: repo.id,
      targetBranchName: 'experimental',
      confirmOverwrite: true,
    );
    expect(switchedRepo.currentBranch, 'experimental');
    expect(await saveFile.readAsString(), 'boss-1-defeated');

    // Advance experimental -> diverges from initial snapshot
    await saveFile.writeAsString('secret-ending');
    final expSnap = await engine.createSnapshot(
      repositoryId: repo.id,
      author: 'Tester',
      message: 'Secret ending',
      operationType: OperationType.experimental,
    );
    expect(expSnap.branch, 'experimental');
    expect(expSnap.parentId, init.initialSnapshot.id);
    expect(mainSnap.parentId, init.initialSnapshot.id);

    final expHistory = await engine.getBranchHistory(repo.id, 'experimental');
    expect(expHistory.map((s) => s.id), [
      expSnap.id,
      init.initialSnapshot.id,
      repo.originSnapshotId,
    ]);
  });

  test('safe snapshot restore preserves history and creates restore snapshot', () async {
    final saveFile = File(p.join(saveDir.path, 'hero.sav'));
    await saveFile.writeAsString('level-1');

    final game = makeTestGame();
    await gameDao.insertGame(game);
    final init = await engine.initializeRepository(
      game: game,
      initialFilePaths: [saveFile.path],
    );
    final repo = init.repository;

    await saveFile.writeAsString('level-50');
    final snap2 = await engine.createSnapshot(
      repositoryId: repo.id,
      author: 'Tester',
      message: 'Level 50',
    );

    // Make dirty uncommitted change on disk
    await saveFile.writeAsString('corrupted-unsaved');
    expect(await engine.hasPendingChanges(repo.id), isTrue);

    // Restore without confirmOverwrite must throw
    await expectLater(
      () => engine.restoreSnapshot(
        repositoryId: repo.id,
        snapshotId: init.initialSnapshot.id,
        author: 'Tester',
        confirmOverwrite: false,
      ),
      throwsA(isA<DirtyWorkingStateException>()),
    );

    // Confirm restore
    final restoreSnap = await engine.restoreSnapshot(
      repositoryId: repo.id,
      snapshotId: init.initialSnapshot.id,
      author: 'Tester',
      confirmOverwrite: true,
    );

    expect(await saveFile.readAsString(), 'level-1');
    expect(restoreSnap.parentId, snap2.id); // History preserved!
    expect(restoreSnap.annotation?.operationType, OperationType.restoredSave);
  });

  test('persists repository and history across database reopen (app restart)', () async {
    final saveFile = File(p.join(saveDir.path, 'world.sav'));
    await saveFile.writeAsString('day-1');

    final game = makeTestGame();
    await gameDao.insertGame(game);
    final init = await engine.initializeRepository(
      game: game,
      initialFilePaths: [saveFile.path],
    );

    await saveFile.writeAsString('day-2');
    final snap2 = await engine.createSnapshot(
      repositoryId: init.repository.id,
      author: 'Tester',
      message: 'Day 2',
    );

    // Close DB and recreate all DAOs + Engine
    await dbHelper.close();
    final dbHelper2 = DatabaseHelper(dbPath: layout.databasePath);
    final gameDao2 = GameDao(dbHelper2);
    final repoDao2 = RepositoryDao(dbHelper2);
    final engine2 = VersionEngine(
      gameDao: gameDao2,
      repoDao: repoDao2,
      layout: layout,
    );

    final loadedGames = await gameDao2.getAllGames();
    expect(loadedGames.length, 1);
    expect(loadedGames.first.name, 'Elden Ring');

    final history = await engine2.getBranchHistory(init.repository.id, 'main');
    expect(history.length, 3); // snap2 -> initial -> vault-origin
    expect(history.first.id, snap2.id);

    final report = await engine2.verifyRepositoryIntegrity(init.repository.id);
    expect(report.isValid, isTrue);

    await dbHelper2.close();
  });
}
