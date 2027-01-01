import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:file_stalker/domain/models/game.dart';
import 'package:file_stalker/domain/models/game_profile.dart';
import 'package:file_stalker/services/game_profile_database_service.dart';

void main() {
  late Directory tempRoot;
  late Directory profilesDir;
  late GameProfileDatabaseService service;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('game_profile_db_test_');
    profilesDir = Directory(p.join(tempRoot.path, 'profiles'));
    service = GameProfileDatabaseService(profilesDir);
    await service.load();
  });

  tearDown(() async {
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  test('seeds standalone game_profiles.json with Steam profiles', () async {
    expect(await service.databaseFile.exists(), isTrue);

    final elden = await service.findBySteamAppId('1245620');
    expect(elden, isNotNull);
    expect(elden!.name, 'Elden Ring');
    expect(elden.tags, contains('fromsoftware'));

    final reventure = await service.findBySteamAppId('900270');
    expect(reventure, isNotNull);
    expect(reventure!.name, 'Reventure');
    expect(
      reventure.forPlatform('windows')?.registryKeys,
      contains(r'HKCU\Software\Pixelatto\Reventure'),
    );
  });

  test('persists custom user profiles and resolves prefill paths', () async {
    final saveDir = Directory(p.join(tempRoot.path, 'MyGameSaves'));
    await saveDir.create(recursive: true);

    await service.upsertProfile(
      GameProfileEntry(
        id: 'steam_999999',
        name: 'Custom Steam Game',
        steamAppId: '999999',
        provider: GameProviderType.steam,
        tags: const ['steam', 'custom'],
        platforms: {
          'windows': GamePlatformProfile(
            savePaths: [saveDir.path],
            excludePatterns: const ['*.tmp'],
          ),
        },
      ),
    );

    // Reload from disk to confirm persistence in separate JSON DB
    final reloaded = GameProfileDatabaseService(profilesDir);
    await reloaded.load();
    final found = await reloaded.findBySteamAppId('999999');
    expect(found, isNotNull);

    final prefill = await reloaded.buildPrefill(found!, osTag: 'windows');
    expect(prefill.tags, ['steam', 'custom']);
    expect(prefill.existingPaths, [saveDir.path]);
    expect(prefill.excludePatterns, ['*.tmp']);
  });

  test('supports optional platforms, architectures, and mixed file/regedit branches', () async {
    final saveDir = Directory(p.join(tempRoot.path, 'saves'));
    await saveDir.create(recursive: true);

    await service.upsertProfile(
      GameProfileEntry(
        id: 'custom_multi_branch',
        name: 'Multi Branch Game',
        tags: const ['pc'],
        defaultArchitectures: const ['x64', 'arm64'],
        branches: [
          GameBranchProfile(
            name: 'saves',
            description: 'Save files only',
            savePaths: [saveDir.path],
            excludePatterns: const ['*.bak'],
            platforms: const ['windows', 'linux'],
          ),
          const GameBranchProfile(
            name: 'registry',
            description: 'Regedit keys only',
            registryKeys: [r'HKCU\Software\Demo\Game'],
            platforms: ['windows'],
            architectures: ['x64'],
          ),
          GameBranchProfile(
            name: 'combined',
            description: 'Files + regedit together',
            savePaths: [saveDir.path],
            registryKeys: const [r'HKCU\Software\Demo\Prefs'],
          ),
        ],
      ),
    );

    final reloaded = GameProfileDatabaseService(profilesDir);
    await reloaded.load();
    final entry = (await reloaded.findByName('Multi Branch Game'))!;

    // Windows x64 gets all 3 branches
    final winX64 = await reloaded.buildPrefill(
      entry,
      osTag: 'windows',
      architecture: 'x64',
    );
    expect(
      winX64.branches.map((b) => b.name).toList(),
      ['saves', 'registry', 'combined'],
    );
    expect(winX64.branches[0].existingPaths, [saveDir.path]);
    expect(winX64.branches[1].registryKeys, [r'HKCU\Software\Demo\Game']);
    expect(winX64.branches[2].existingPaths, [saveDir.path]);
    expect(winX64.branches[2].registryKeys, [r'HKCU\Software\Demo\Prefs']);

    // Linux arm64 skips the Windows/x64-only 'registry' branch
    final linuxArm = await reloaded.buildPrefill(
      entry,
      osTag: 'linux',
      architecture: 'arm64',
    );
    expect(linuxArm.branches.map((b) => b.name).toList(), ['saves', 'combined']);
  });
}
