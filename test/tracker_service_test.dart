import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:file_stalker/persistence/database_helper.dart';
import 'package:file_stalker/persistence/game_dao.dart';
import 'package:file_stalker/persistence/repository_dao.dart';
import 'package:file_stalker/persistence/repository_layout.dart';
import 'package:file_stalker/services/file_tracker_service.dart';
import 'package:file_stalker/services/regedit_tracker_service.dart';
import 'package:file_stalker/services/version_engine.dart';
import 'package:file_stalker/services/windows_registry_tracker.dart';

void main() {
  test('RegeditTrackerService serializes deterministic .reg format', () {
    const sample = r'''
HKEY_CURRENT_USER\Software\DemoGame
    Volume    REG_DWORD    0x64
    Player    REG_SZ    Zelda
''';
    final parsed = WindowsRegistryTracker.parseRegQueryOutput(sample);
    final reg = RegeditTrackerService.serializeToRegFile(parsed);

    expect(reg, contains('Windows Registry Editor Version 5.00'));
    expect(reg, contains(r'[HKEY_CURRENT_USER\Software\DemoGame]'));
    expect(reg, contains('"Player"="Zelda"'));
    expect(reg, contains('"Volume"=dword:00000064'));
  });

  test('RegeditTrackerService implements TrackerService with active-game guard', () async {
    final TrackerService svc = RegeditTrackerService();
    final regSvc = svc as RegeditTrackerService;
    expect(svc.trackerId, 'regedit');

    regSvc.registerKey('repo-1', r'HKCU\Software\Game1');
    regSvc.registerKey('repo-2', r'HKCU\Software\Game2');

    // Off until active repo matches
    expect(regSvc.activeWatchedKeys, isEmpty);

    regSvc.setActiveRepository('repo-1');
    expect(regSvc.activeWatchedKeys, [r'HKCU\Software\Game1']);

    // Pausing stops watching repo-1
    svc.setRepositoryPaused('repo-1', true);
    expect(regSvc.activeWatchedKeys, isEmpty);

    // Non-Windows restore throws UnsupportedError
    if (!Platform.isWindows) {
      await expectLater(
        () => svc.restoreBytes(r'HKCU\Software\Game1', utf8.encode('test')),
        throwsA(isA<UnsupportedError>()),
      );
    }

    await svc.dispose();
  });

  test('FileTrackerService implements TrackerService.restoreBytes atomically', () async {
    final tempDir = await Directory.systemTemp.createTemp('tracker_restore_');
    try {
      final layout = RepositoryLayout(tempDir);
      final db = DatabaseHelper(dbPath: layout.databasePath);
      final gameDao = GameDao(db);
      final repoDao = RepositoryDao(db);
      final engine = VersionEngine(gameDao: gameDao, repoDao: repoDao, layout: layout);

      final TrackerService svc = FileTrackerService(
        gameDao: gameDao,
        repoDao: repoDao,
        versionEngine: engine,
      );
      expect(svc.trackerId, 'file');

      final dest = p.join(tempDir.path, 'sub', 'restored.sav');
      await svc.restoreBytes(dest, utf8.encode('exact-bytes'));
      expect(await File(dest).readAsString(), 'exact-bytes');

      await svc.dispose();
      await db.close();
    } finally {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    }
  });
}
