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

  test('filterRegistryEntries separates save/config from noisy Window_* values', () {
    final parsed = WindowsRegistryTracker.parseRegQueryOutput(r'''
HKEY_CURRENT_USER\Software\DemoGame
    Option_Level    REG_BINARY    001122
    Option_Music    REG_DWORD    0x1
    Key_Jump    REG_DWORD    0x20
    Joy_Start    REG_DWORD    0x7
    Window_TopX    REG_DWORD    0x100
    Window_TopY    REG_DWORD    0x200
    Window_SizeX    REG_DWORD    0x780
    Window_SizeY    REG_DWORD    0x438
''');

    final filtered = WindowsRegistryTracker.filterRegistryEntries(
      parsed,
      includeValues: ['Option_*', 'Key_*', 'Joy_*'],
      excludeValues: ['Window_*'],
    );
    final keys = filtered[r'HKEY_CURRENT_USER\Software\DemoGame']!.keys.toList();
    expect(keys, ['Joy_Start', 'Key_Jump', 'Option_Level', 'Option_Music']);

    // Save-only filter
    final saveOnly = WindowsRegistryTracker.filterRegistryEntries(
      parsed,
      includeValues: ['Option_Level'],
    );
    expect(
      saveOnly[r'HKEY_CURRENT_USER\Software\DemoGame']!.keys.toList(),
      ['Option_Level'],
    );
  });

  test('writeEmptyStateFile creates exists:false placeholder and persists filters', () async {
    final tempDir = await Directory.systemTemp.createTemp('reg_empty_test_');
    try {
      final file = await WindowsRegistryTracker.writeEmptyStateFile(
        keyPath: r'HKCU\Software\FutureGame',
        outputDir: tempDir,
        includeValues: ['Option_*'],
        excludeValues: ['Window_*'],
      );
      expect(await file.exists(), isTrue);
      expect(await WindowsRegistryTracker.readExistsFromFile(file.path), isFalse);
      final filters = await WindowsRegistryTracker.readFiltersFromFile(file.path);
      expect(filters.includeValues, ['Option_*']);
      expect(filters.excludeValues, ['Window_*']);
    } finally {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    }
  });

  test('missing key switches to normal mode and triggers callback once created', () async {
    final tempDir = await Directory.systemTemp.createTemp('reg_transition_test_');
    try {
      final events = <String>[];
      var keyExists = false;
      var valueData = '0x1';
      var exportCalls = 0;

      Future<File> fakeExporter({
        required String keyPath,
        required Directory outputDir,
        required List<String> includeValues,
        required List<String> excludeValues,
      }) async {
        exportCalls++;
        if (!keyExists) {
          return WindowsRegistryTracker.writeEmptyStateFile(
            keyPath: keyPath,
            outputDir: outputDir,
            includeValues: includeValues,
            excludeValues: excludeValues,
          );
        }
        final file = File('${outputDir.path}/fake.reg.json');
        await file.writeAsString(
          '{"registryKey":"HKCU\\\\Software\\\\FutureGame","exists":true,"entries":{"v":"$valueData"}}',
        );
        return file;
      }

      final watcher = WindowsRegistryWatcher(
        onKeyChanged: (repoId, keyPath, file) {
          events.add('$repoId:$keyPath');
        },
      );
      watcher.registerKey(
        repositoryId: 'repo-1',
        keyPath: r'HKCU\Software\FutureGame',
        outputDir: tempDir,
      );
      watcher.setActiveRepository('repo-1');

      final t0 = DateTime.utc(2027, 1, 1, 12, 0, 0);
      await watcher.pollOnce(now: t0, exporter: fakeExporter);
      expect(exportCalls, 1);
      expect(watcher.isKeyMissing(r'HKCU\Software\FutureGame'), isTrue);
      expect(events, isEmpty);

      // Before 1 minute elapses, missing key is skipped.
      await watcher.pollOnce(
        now: t0.add(const Duration(seconds: 30)),
        exporter: fakeExporter,
      );
      expect(exportCalls, 1);

      // Key is created; retry at 1 minute detects it and switches to normal mode.
      keyExists = true;
      await watcher.pollOnce(
        now: t0.add(const Duration(minutes: 1)),
        exporter: fakeExporter,
      );
      expect(exportCalls, 2);
      expect(watcher.isKeyMissing(r'HKCU\Software\FutureGame'), isFalse);
      expect(events, [r'repo-1:HKCU\Software\FutureGame']);

      // In normal mode, checks resume without waiting 1 minute.
      await watcher.pollOnce(
        now: t0.add(const Duration(minutes: 1, seconds: 10)),
        exporter: fakeExporter,
      );
      expect(exportCalls, 3);
      // Unchanged hash does not re-fire callback.
      expect(events.length, 1);

      // Changed value in normal mode fires callback immediately.
      valueData = '0x2';
      await watcher.pollOnce(
        now: t0.add(const Duration(minutes: 1, seconds: 20)),
        exporter: fakeExporter,
      );
      expect(exportCalls, 4);
      expect(events.length, 2);

      watcher.dispose();
    } finally {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    }
  });

  test('extractValueNames returns sorted unique names across subkeys', () {
    final parsed = WindowsRegistryTracker.parseRegQueryOutput(r'''
HKEY_CURRENT_USER\Software\DemoGame
    Window_TopX    REG_DWORD    0x100
    Option_Level    REG_BINARY    001122

HKEY_CURRENT_USER\Software\DemoGame\Input
    Option_Level    REG_DWORD    0x1
    Key_Jump    REG_DWORD    0x20
''');

    expect(
      WindowsRegistryTracker.extractValueNames(parsed),
      ['Key_Jump', 'Option_Level', 'Window_TopX'],
    );
  });
}
