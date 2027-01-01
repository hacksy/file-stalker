import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:file_stalker/services/windows_registry_tracker.dart';

void main() {
  test('normalizeKeyPath shortens HKEY_CURRENT_USER and HKEY_LOCAL_MACHINE', () {
    expect(
      WindowsRegistryTracker.normalizeKeyPath(
        r'HKEY_CURRENT_USER\Software\Team Cherry\Hollow Knight',
      ),
      r'HKCU\Software\Team Cherry\Hollow Knight',
    );
    expect(
      WindowsRegistryTracker.normalizeKeyPath(
        r'HKEY_LOCAL_MACHINE\SOFTWARE\Test',
      ),
      r'HKLM\SOFTWARE\Test',
    );
  });

  test('parseRegQueryOutput parses deterministically for hashing and diffing', () {
    const sample = r'''
HKEY_CURRENT_USER\Software\DemoGame
    Volume    REG_DWORD    0x64
    PlayerName    REG_SZ    Link

HKEY_CURRENT_USER\Software\DemoGame\Audio
    Mute    REG_DWORD    0x0
''';

    final parsed = WindowsRegistryTracker.parseRegQueryOutput(sample);
    expect(parsed.keys.toList(), [
      r'HKEY_CURRENT_USER\Software\DemoGame',
      r'HKEY_CURRENT_USER\Software\DemoGame\Audio',
    ]);
    final rootVals = parsed[r'HKEY_CURRENT_USER\Software\DemoGame']!;
    // Sorted value names for deterministic hashing
    expect(rootVals.keys.toList(), ['PlayerName', 'Volume']);
    expect(rootVals['PlayerName']?['type'], 'REG_SZ');
    expect(rootVals['PlayerName']?['data'], 'Link');
    expect(rootVals['Volume']?['data'], '0x64');
  });

  test('exportKeyToFile throws UnsupportedError outside Windows', () async {
    if (!Platform.isWindows) {
      await expectLater(
        () => WindowsRegistryTracker.exportKeyToFile(
          keyPath: r'HKCU\Software\Test',
          outputDir: Directory.systemTemp,
        ),
        throwsA(isA<UnsupportedError>()),
      );
    }
  });

  test('WindowsRegistryWatcher only watches active game by default', () {
    final watcher = WindowsRegistryWatcher();
    expect(watcher.onlyWhenActiveGame, isTrue);

    watcher.registerKey(
      repositoryId: 'repo-a',
      keyPath: r'HKCU\Software\GameA',
      outputDir: Directory.systemTemp,
    );
    watcher.registerKey(
      repositoryId: 'repo-b',
      keyPath: r'HKCU\Software\GameB',
      outputDir: Directory.systemTemp,
    );

    // No active game -> watches nothing
    expect(watcher.activeWatchedKeys, isEmpty);

    // Active game = repo-a -> watches only GameA's key
    watcher.setActiveRepository('repo-a');
    expect(watcher.activeWatchedKeys, [r'HKCU\Software\GameA']);

    // Disable option -> watches all registered keys
    watcher.onlyWhenActiveGame = false;
    expect(
      watcher.activeWatchedKeys.toSet(),
      {r'HKCU\Software\GameA', r'HKCU\Software\GameB'},
    );

    watcher.dispose();
  });

  test('readKeyPathFromFile restores persisted registry key across restarts', () async {
    final tempDir = await Directory.systemTemp.createTemp('reg_restore_test_');
    try {
      final regFile = File('${tempDir.path}/reg_hkcu_game.reg.json');
      await regFile.writeAsString(
        r'{"registryKey": "HKCU\\Software\\Pixelatto\\Reventure", "entries": {}}',
      );

      final key = await WindowsRegistryTracker.readKeyPathFromFile(regFile.path);
      expect(key, r'HKCU\Software\Pixelatto\Reventure');

      final watcher = WindowsRegistryWatcher();
      watcher.registerKey(
        repositoryId: 'repo-rev',
        keyPath: key!,
        outputDir: tempDir,
      );
      watcher.setActiveRepository('repo-rev');
      expect(watcher.activeWatchedKeys, [r'HKCU\Software\Pixelatto\Reventure']);
      watcher.dispose();
    } finally {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    }
  });
}
