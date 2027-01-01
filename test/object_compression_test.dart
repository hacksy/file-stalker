import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:file_stalker/domain/models/game.dart';
import 'package:file_stalker/persistence/database_helper.dart';
import 'package:file_stalker/persistence/game_dao.dart';
import 'package:file_stalker/persistence/repository_dao.dart';
import 'package:file_stalker/persistence/repository_layout.dart';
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

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('obj_compress_test_');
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
  });

  tearDown(() async {
    await dbHelper.close();
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  test('new games default to compressed blobs while keeping images raw', () async {
    final textSave = File(p.join(gameDir.path, 'world.json'));
    final repetitiveContent = '{"tile":"grass","hp":100}\n' * 120;
    await textSave.writeAsString(repetitiveContent);

    final screenshot = File(p.join(gameDir.path, 'shot.png'));
    final pngBytes = List<int>.filled(4000, 0x41); // highly compressible bytes, but .png must stay raw!
    await screenshot.writeAsBytes(pngBytes);

    final game = Game(
      id: 'g-comp',
      name: 'CompressedGame',
      provider: GameProviderType.manual,
      providerId: 'g-comp',
      createdAt: DateTime.now().toUtc(),
    );
    expect(game.compressBlobs, isTrue);
    await gameDao.insertGame(game);

    final init = await engine.initializeRepository(
      game: game,
      initialFilePaths: [textSave.path, screenshot.path],
    );
    final store = layout.objectStoreFor(init.repository.gameReference);

    final textEntry = init.initialSnapshot.fileTree
        .firstWhere((e) => e.fileName == 'world.json');
    final imgEntry = init.initialSnapshot.fileTree
        .firstWhere((e) => e.fileName == 'shot.png');

    expect(await store.isCompressedObject(textEntry.sha256Hash), isTrue);
    expect(await store.isCompressedObject(imgEntry.sha256Hash), isFalse);

    // Byte-exact integrity verification and restore
    expect((await engine.verifyRepositoryIntegrity(init.repository.id)).isValid, isTrue);
    final restoredBytes = await store.readObjectBytes(textEntry.sha256Hash);
    expect(String.fromCharCodes(restoredBytes), repetitiveContent);

    final restorePath = p.join(tempRoot.path, 'restored_world.json');
    await store.restoreObjectToPath(textEntry.sha256Hash, restorePath);
    expect(await File(restorePath).readAsString(), repetitiveContent);
  });

  test('migrates legacy uncompressed repository safely without compressing images', () async {
    final textSave = File(p.join(gameDir.path, 'save.txt'));
    final content = 'QUEST_STATE=COMPLETE\n' * 150;
    await textSave.writeAsString(content);

    final shot = File(p.join(gameDir.path, 'password.png'));
    await shot.writeAsBytes(List<int>.filled(3000, 0x42));

    // Legacy game with compressBlobs = false
    final legacyGame = Game(
      id: 'g-legacy',
      name: 'LegacyGame',
      provider: GameProviderType.emulator,
      providerId: 'g-legacy',
      compressBlobs: false,
      createdAt: DateTime.now().toUtc(),
    );
    await gameDao.insertGame(legacyGame);

    final init = await engine.initializeRepository(
      game: legacyGame,
      initialFilePaths: [textSave.path, shot.path],
    );
    final store = layout.objectStoreFor(init.repository.gameReference);

    final textEntry = init.initialSnapshot.fileTree
        .firstWhere((e) => e.fileName == 'save.txt');
    final imgEntry = init.initialSnapshot.fileTree
        .firstWhere((e) => e.fileName == 'password.png');

    expect(await store.isCompressedObject(textEntry.sha256Hash), isFalse);
    expect(await store.isCompressedObject(imgEntry.sha256Hash), isFalse);

    // Run migration
    final migration = await engine.migrateRepositoryCompression(init.repository.id);
    expect(migration.migratedCount, 1);
    expect(migration.bytesSaved, greaterThan(0));

    // Text blob is now compressed, image blob stayed raw!
    expect(await store.isCompressedObject(textEntry.sha256Hash), isTrue);
    expect(await store.isCompressedObject(imgEntry.sha256Hash), isFalse);

    // Game flag flipped to compressBlobs = true for future snapshots
    final updatedGame = await gameDao.getGameById(legacyGame.id);
    expect(updatedGame?.compressBlobs, isTrue);

    // Full integrity check passes
    expect((await engine.verifyRepositoryIntegrity(init.repository.id)).isValid, isTrue);
  });
}
