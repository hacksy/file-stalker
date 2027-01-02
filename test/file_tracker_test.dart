import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:file_stalker/domain/models/game.dart';
import 'package:file_stalker/domain/models/tracked_file.dart';
import 'package:file_stalker/domain/models/tracking_target.dart';
import 'package:file_stalker/persistence/database_helper.dart';
import 'package:file_stalker/persistence/game_dao.dart';
import 'package:file_stalker/persistence/repository_dao.dart';
import 'package:file_stalker/persistence/repository_layout.dart';
import 'package:file_stalker/services/file_tracker_service.dart';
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
  late FileTrackerService tracker;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('file_tracker_test_');
    appDataDir = Directory(p.join(tempRoot.path, 'app_data'));
    saveDir = Directory(p.join(tempRoot.path, 'saves'));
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
    tracker = FileTrackerService(
      gameDao: gameDao,
      repoDao: repoDao,
      versionEngine: engine,
      stabilityDelay: const Duration(milliseconds: 120),
      autoSnapshotDebounce: const Duration(milliseconds: 300),
      autoSnapshotEnabled: true,
    );
  });

  tearDown(() async {
    await tracker.dispose();
    await dbHelper.close();
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  test('detects file modification and creates one debounced auto-snapshot', () async {
    final saveFile = File(p.join(saveDir.path, 'autosave.bin'));
    await saveFile.writeAsString('initial-save');

    final game = Game(
      id: 'g1',
      name: 'Cyberpunk 2077',
      provider: GameProviderType.steam,
      providerId: '1091500',
      createdAt: DateTime.now().toUtc(),
    );
    await gameDao.insertGame(game);

    final init = await engine.initializeRepository(
      game: game,
      initialFilePaths: [saveFile.path],
    );
    final repo = init.repository;

    await tracker.syncWatchesForRepository(repo.id);
    // Give DirectoryWatcher a brief moment to attach on Windows.
    await Future<void>.delayed(const Duration(milliseconds: 250));

    final snapshotCreatedCompleter = Completer<void>();
    final sub = tracker.events.listen((event) {
      if (event.snapshotCreated && !snapshotCreatedCompleter.isCompleted) {
        snapshotCreatedCompleter.complete();
      }
    });

    // Simulate multiple rapid writes from one logical game save.
    await saveFile.writeAsString('save-chunk-1');
    await Future<void>.delayed(const Duration(milliseconds: 40));
    await saveFile.writeAsString('save-chunk-2-final');

    await snapshotCreatedCompleter.future.timeout(const Duration(seconds: 6));
    await sub.cancel();

    // Wait slightly to ensure no duplicate snapshots are created.
    await Future<void>.delayed(const Duration(milliseconds: 450));

    final history = await engine.getBranchHistory(repo.id, 'main');
    // Exactly 3 snapshots: auto-snapshot -> initial -> vault-origin
    expect(history.length, 3);
    expect(history.first.message, 'Auto-snapshot on file change');

    // Original content still in object store
    final objectStore = layout.objectStoreFor(repo.gameReference);
    final origBytes = await objectStore
        .readObjectBytes(init.initialSnapshot.fileTree.first.sha256Hash);
    expect(String.fromCharCodes(origBytes), 'initial-save');
  });

  test('manual refresh detects modified and deleted files', () async {
    final saveFile = File(p.join(saveDir.path, 'manual.sav'));
    await saveFile.writeAsString('v1');

    final game = Game(
      id: 'g2',
      name: 'Manual Game',
      provider: GameProviderType.manual,
      providerId: 'g2',
      createdAt: DateTime.now().toUtc(),
    );
    await gameDao.insertGame(game);

    final init = await engine.initializeRepository(
      game: game,
      initialFilePaths: [saveFile.path],
    );
    final repo = init.repository;

    // Modify file without watcher running
    await saveFile.writeAsString('v2-modified');
    var pending = await tracker.refreshRepository(repo.id);
    expect(pending, isTrue);

    var tracked = await repoDao.getTrackedFiles(repo.id);
    expect(tracked.first.status, TrackedFileStatus.modified);

    // Delete file
    await saveFile.delete();
    pending = await tracker.refreshRepository(repo.id);
    expect(pending, isTrue);

    tracked = await repoDao.getTrackedFiles(repo.id);
    expect(tracked.first.status, TrackedFileStatus.missing);
  });

  test('shouldTriggerAutoSnapshot supports active, passive, and excluded modes', () {
    final now = DateTime.now().toUtc();
    final targets = [
      TrackingTarget(
        id: 't-folder',
        repositoryId: 'r1',
        path: '/saves',
        isDirectory: true,
        autoSnapshot: true,
        excludePatterns: const ['*.tmp'],
        createdAt: now,
        updatedAt: now,
      ),
      TrackingTarget(
        id: 't-config-passive',
        repositoryId: 'r1',
        path: '/saves/config.ini',
        isDirectory: false,
        autoSnapshot: false,
        createdAt: now,
        updatedAt: now,
      ),
      TrackingTarget(
        id: 't-standalone-passive',
        repositoryId: 'r1',
        path: '/other/settings.cfg',
        isDirectory: false,
        autoSnapshot: false,
        createdAt: now,
        updatedAt: now,
      ),
    ];

    // Normal save in active folder -> triggers snapshot
    expect(
      FileTrackerService.shouldTriggerAutoSnapshot(
        changedPath: '/saves/slot1.sav',
        targets: targets,
      ),
      isTrue,
    );
    // Passive file override inside active folder -> does NOT trigger snapshot
    expect(
      FileTrackerService.shouldTriggerAutoSnapshot(
        changedPath: '/saves/config.ini',
        targets: targets,
      ),
      isFalse,
    );
    // Standalone passive file -> does NOT trigger snapshot
    expect(
      FileTrackerService.shouldTriggerAutoSnapshot(
        changedPath: '/other/settings.cfg',
        targets: targets,
      ),
      isFalse,
    );
    // Excluded file in active folder -> does NOT trigger snapshot
    expect(
      FileTrackerService.shouldTriggerAutoSnapshot(
        changedPath: '/saves/temp.tmp',
        targets: targets,
      ),
      isFalse,
    );
  });

  test('passive tracking target autoSnapshot=false persists in SQLite', () async {
    final saveFile = File(p.join(saveDir.path, 'slot1.sav'));
    final cfgFile = File(p.join(saveDir.path, 'config.ini'));
    await saveFile.writeAsString('s1');
    await cfgFile.writeAsString('c1');

    final game = Game(
      id: 'g3',
      name: 'Hyrule Warriors 2',
      provider: GameProviderType.emulator,
      providerId: 'hw2',
      createdAt: DateTime.now().toUtc(),
    );
    await gameDao.insertGame(game);

    final init = await engine.initializeRepository(
      game: game,
      initialFilePaths: [saveFile.path],
    );
    final repo = init.repository;

    final target = await engine.addTrackingTarget(
      repositoryId: repo.id,
      path: cfgFile.path,
      isDirectory: false,
      autoSnapshot: false,
    );
    expect(target.autoSnapshot, isFalse);

    final reloaded = await repoDao.getTrackingTargetById(target.id);
    expect(reloaded, isNotNull);
    expect(reloaded!.autoSnapshot, isFalse);
  });
}
