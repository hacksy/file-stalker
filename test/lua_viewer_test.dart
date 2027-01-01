import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:file_stalker/domain/models/game.dart';
import 'package:file_stalker/domain/models/lua_viewer.dart';
import 'package:file_stalker/domain/models/snapshot.dart';
import 'package:file_stalker/services/dart_viewer_registry.dart';
import 'package:file_stalker/services/lua_viewer_service.dart';

void main() {
  late Directory tempRoot;
  late Directory viewersDir;
  late LuaViewerService service;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('lua_viewer_test_');
    viewersDir = Directory(p.join(tempRoot.path, 'viewers'));
    service = LuaViewerService(viewersDir);
    await service.ensureInitialized();
  });

  tearDown(() async {
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  test('computeViewerKey uses steam:<appId> for Steam and hash prefix for ROMs', () {
    final steamGame = Game(
      id: 'g-steam',
      name: 'Elden Ring',
      provider: GameProviderType.steam,
      providerId: '1245620',
      createdAt: DateTime.now().toUtc(),
    );
    expect(LuaViewerService.computeViewerKey(steamGame), 'steam:1245620');

    final nesGame = Game(
      id: 'g-nes',
      name: 'The Legend of Zelda',
      provider: GameProviderType.emulator,
      providerId: 'nes-zelda',
      createdAt: DateTime.now().toUtc(),
    );
    final snap = Snapshot(
      id: 'snap-1',
      repositoryId: 'repo-1',
      parentId: null,
      timestamp: DateTime.now().toUtc(),
      branch: 'main',
      author: 'Player',
      fileTree: const [
        SnapshotFileEntry(
          relativeId: 'zelda.nes',
          originalPath: '/roms/zelda.nes',
          fileName: 'zelda.nes',
          sha256Hash: 'abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890',
          fileSize: 131072,
        ),
      ],
    );
    expect(
      LuaViewerService.computeViewerKey(nesGame, snapshot: snap),
      'hash:abcdef123456',
    );
  });

  test('matches legend-of-zelda-<hash>.lua and parses rich preview metadata', () async {
    final scriptFile = File(
      p.join(viewersDir.path, 'legend-of-zelda-abcdef123456.lua'),
    );
    await scriptFile.writeAsString('''
-- @name Legend of Zelda (NES) Viewer
-- @viewer_keys hash:abcdef123456, custom:zelda-nes
-- @description Displays hearts, triforce shards, and wiki links

return {
  title = "The Legend of Zelda (NES)",
  subtitle = "Hyrule Overworld",
  summary = "Link save slot preview",
  icons = { "sword", "shield", "triforce" },
  details = {
    ["Hearts"] = "12 / 16",
    ["Triforce"] = "6 / 8",
    rupees = "255"
  },
  links = {
    { label = "Wiki", url = "https://zeldawiki.wiki/" }
  }
}
''');

    final nesGame = Game(
      id: 'g-nes',
      name: 'The Legend of Zelda',
      provider: GameProviderType.emulator,
      providerId: 'nes-zelda',
      viewerKey: 'hash:abcdef123456',
      createdAt: DateTime.now().toUtc(),
    );
    final snap = Snapshot(
      id: 'snap-1',
      repositoryId: 'repo-1',
      parentId: null,
      timestamp: DateTime.now().toUtc(),
      branch: 'main',
      author: 'Player',
      fileTree: const [
        SnapshotFileEntry(
          relativeId: 'zelda.sav',
          originalPath: '/saves/zelda.sav',
          fileName: 'zelda.sav',
          sha256Hash: 'abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890',
          fileSize: 8192,
        ),
      ],
    );

    final match = await service.matchScriptForGame(nesGame, snapshot: snap);
    expect(match, isNotNull);
    expect(match!.script.displayName, 'Legend of Zelda (NES) Viewer');
    expect(match.matchedKey, 'hash:abcdef123456');

    final result = await service.runViewerScript(
      script: match.script,
      game: nesGame,
      snapshot: snap,
      matchedKey: match.matchedKey,
    );
    expect(result.title, 'The Legend of Zelda (NES)');
    expect(result.subtitle, 'Hyrule Overworld');
    expect(result.icons, ['sword', 'shield', 'triforce']);
    expect(result.details['Hearts'], '12 / 16');
    expect(result.details['rupees'], '255');
    expect(result.links.length, 1);
    expect(result.links.first.label, 'Wiki');
  });

  test('matches Steam game script by steam:<appId>', () async {
    final scriptFile = File(p.join(viewersDir.path, 'elden-ring.lua'));
    await scriptFile.writeAsString('''
-- @name Elden Ring Save Viewer
-- @viewer_key steam:1245620

return {
  title = "Elden Ring",
  details = { ["Zone"] = "Limgrave" }
}
''');

    final steamGame = Game(
      id: 'g-er',
      name: 'Elden Ring',
      provider: GameProviderType.steam,
      providerId: '1245620',
      createdAt: DateTime.now().toUtc(),
    );

    final match = await service.matchScriptForGame(steamGame);
    expect(match, isNotNull);
    expect(match!.matchedKey, 'steam:1245620');
  });

  test('DartViewerRegistry auto-previews screenshot image inside snapshot', () async {
    final registry = DartViewerRegistry();
    final input = SnapshotViewerInput(
      gameName: 'Metroid Password Tracker',
      viewerKey: 'custom:metroid-pwd',
      snapshotId: 'snap-pwd',
      primaryFileName: 'password.png',
      primaryFilePath: '/objects/ab/password_blob',
      files: const [
        {
          'fileName': 'password.png',
          'objectPath': '/objects/ab/password_blob',
          'fileSize': 24576,
        },
      ],
    );

    final result = await registry.runMatching(input);
    expect(result, isNotNull);
    expect(result!.engineUsed, 'dart');
    expect(result.thumbnailPath, '/objects/ab/password_blob');
    expect(result.previewFile, 'password.png');
  });

  test('custom Dart viewer receives global filename and text contents', () async {
    final registry = DartViewerRegistry();
    registry.register(
      DartSnapshotViewer(
        id: 'custom_password_text',
        displayName: 'Password Text Viewer',
        viewerKeys: const ['custom:metroid-pwd'],
        preview: (input) async => LuaViewerResult(
          scriptFileName: 'metroid_pwd.dart',
          matchedKey: input.viewerKey,
          title: input.primaryFileName,
          details: {'Password': input.primaryFileText ?? ''},
          engineUsed: 'dart',
        ),
      ),
    );

    final input = const SnapshotViewerInput(
      gameName: 'Metroid',
      viewerKey: 'custom:metroid-pwd',
      snapshotId: 'snap-1',
      primaryFileName: 'password.txt',
      primaryFileText: 'JUSTIN BAILEY ------ ------',
      files: [],
    );

    final result = await registry.runMatching(input);
    expect(result?.details['Password'], 'JUSTIN BAILEY ------ ------');
    expect(result?.title, 'password.txt');
  });

  test('Lua previewFile resolves to matching snapshot objectPath', () async {
    final scriptFile = File(p.join(viewersDir.path, 'pwd-viewer.lua'));
    await scriptFile.writeAsString('''
-- @name Password Screenshot Viewer
-- @viewer_key custom:pwd-game

return {
  title = "Saved Password Screenshot",
  previewFile = "shot.png"
}
''');

    final game = Game(
      id: 'g-pwd',
      name: 'Password Game',
      provider: GameProviderType.manual,
      providerId: 'g-pwd',
      viewerKey: 'custom:pwd-game',
      createdAt: DateTime.now().toUtc(),
    );
    final snap = Snapshot(
      id: 'snap-shot',
      repositoryId: 'repo-1',
      parentId: null,
      timestamp: DateTime.now().toUtc(),
      branch: 'main',
      author: 'Player',
      fileTree: const [
        SnapshotFileEntry(
          relativeId: 'shot.png',
          originalPath: '/saves/shot.png',
          fileName: 'shot.png',
          sha256Hash: '1111111111112222222222223333333333334444444444445555555555556666',
          fileSize: 1024,
        ),
      ],
    );
    final input = const SnapshotViewerInput(
      gameName: 'Password Game',
      viewerKey: 'custom:pwd-game',
      snapshotId: 'snap-shot',
      primaryFileName: 'shot.png',
      files: [
        {'fileName': 'shot.png', 'objectPath': '/objects/11/shot_blob'},
      ],
    );

    final match = await service.matchScriptForGame(game, snapshot: snap);
    final result = await service.runViewerScript(
      script: match!.script,
      game: game,
      snapshot: snap,
      matchedKey: match.matchedKey,
      input: input,
    );
    expect(result.thumbnailPath, '/objects/11/shot_blob');
  });
}
