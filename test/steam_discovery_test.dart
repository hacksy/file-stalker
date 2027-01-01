import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:file_stalker/services/steam_discovery_service.dart';

void main() {
  late Directory tempRoot;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('steam_discovery_test_');
  });

  tearDown(() async {
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  test('parses libraryfolders.vdf and appmanifest_*.acf', () async {
    final steamRoot = Directory(p.join(tempRoot.path, 'Steam'));
    final secondaryLib = Directory(p.join(tempRoot.path, 'SteamLibrary'));

    await Directory(p.join(steamRoot.path, 'steamapps', 'common', 'Portal 2'))
        .create(recursive: true);
    await Directory(
      p.join(secondaryLib.path, 'steamapps', 'common', 'Hollow Knight'),
    ).create(recursive: true);

    final vdfFile = File(
      p.join(steamRoot.path, 'steamapps', 'libraryfolders.vdf'),
    );
    await vdfFile.writeAsString('''
"libraryfolders"
{
	"0"
	{
		"path"		"${steamRoot.path.replaceAll(r'\', r'\\')}"
		"label"		""
	}
	"1"
	{
		"path"		"${secondaryLib.path.replaceAll(r'\', r'\\')}"
		"label"		"GamesSSD"
	}
}
''');

    await File(p.join(steamRoot.path, 'steamapps', 'appmanifest_620.acf'))
        .writeAsString('''
"AppState"
{
	"appid"		"620"
	"Universe"		"1"
	"name"		"Portal 2"
	"StateFlags"		"4"
	"installdir"		"Portal 2"
}
''');

    await File(
      p.join(secondaryLib.path, 'steamapps', 'appmanifest_367520.acf'),
    ).writeAsString('''
"AppState"
{
	"appid"		"367520"
	"Universe"		"1"
	"name"		"Hollow Knight"
	"StateFlags"		"4"
	"installdir"		"Hollow Knight"
}
''');

    final service = SteamDiscoveryService();
    final games = await service.discoverGames(
      customSteamPaths: [steamRoot.path],
      includeDefaultLocations: false,
    );

    expect(games.length, 2);
    expect(games[0].name, 'Hollow Knight');
    expect(games[0].appId, '367520');
    expect(games[0].isFullyInstalled, isTrue);

    expect(games[1].name, 'Portal 2');
    expect(games[1].appId, '620');
    expect(games[1].installDir, p.join(steamRoot.path, 'steamapps', 'common', 'Portal 2'));
  });
}
