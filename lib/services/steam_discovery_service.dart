import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

class SteamDiscoveredGame {
  final String appId;
  final String name;
  final String installDir;
  final int stateFlags;
  final String libraryPath;

  const SteamDiscoveredGame({
    required this.appId,
    required this.name,
    required this.installDir,
    required this.stateFlags,
    required this.libraryPath,
  });

  /// Steam StateFlags bit 2 (4) indicates Fully Installed.
  bool get isFullyInstalled => (stateFlags & 4) != 0;

  String get stateDescription =>
      isFullyInstalled ? 'Installed' : 'State $stateFlags';

  String get primaryCoverUrl =>
      'https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/$appId/library_600x900_2x.jpg';

  String get fallbackCoverUrl =>
      'https://cdn.cloudflare.steamstatic.com/steam/apps/$appId/library_600x900.jpg';
}

/// Lightweight parser for Valve KeyValues (VDF / ACF) text files.
class VdfParser {
  static Map<String, dynamic> parse(String content) {
    final tokens = _tokenize(content);
    var index = 0;

    Map<String, dynamic> parseObject() {
      final map = <String, dynamic>{};
      while (index < tokens.length) {
        final token = tokens[index];
        if (token == '}') {
          index++;
          return map;
        }
        if (token == '{') {
          index++;
          continue;
        }
        final key = token;
        index++;
        if (index >= tokens.length) break;

        if (tokens[index] == '{') {
          index++;
          map[key] = parseObject();
        } else {
          final value = tokens[index];
          index++;
          map[key] = value;
        }
      }
      return map;
    }

    return parseObject();
  }

  static List<String> _tokenize(String input) {
    final tokens = <String>[];
    var i = 0;
    final len = input.length;

    while (i < len) {
      final c = input[i];
      if (c == ' ' || c == '\t' || c == '\r' || c == '\n') {
        i++;
        continue;
      }
      // Line comment //
      if (c == '/' && i + 1 < len && input[i + 1] == '/') {
        while (i < len && input[i] != '\n') {
          i++;
        }
        continue;
      }
      if (c == '{' || c == '}') {
        tokens.add(c);
        i++;
        continue;
      }
      if (c == '"') {
        i++;
        final sb = StringBuffer();
        while (i < len && input[i] != '"') {
          if (input[i] == '\\' && i + 1 < len) {
            i++;
            sb.write(input[i]);
          } else {
            sb.write(input[i]);
          }
          i++;
        }
        if (i < len && input[i] == '"') i++;
        tokens.add(sb.toString());
        continue;
      }
      // Unquoted token
      final sb = StringBuffer();
      while (i < len &&
          input[i] != ' ' &&
          input[i] != '\t' &&
          input[i] != '\r' &&
          input[i] != '\n' &&
          input[i] != '{' &&
          input[i] != '}') {
        sb.write(input[i]);
        i++;
      }
      tokens.add(sb.toString());
    }
    return tokens;
  }
}

/// Discovers installed Steam games on Windows without requiring Steam
/// authentication or Steam Web API access.
class SteamDiscoveryService {
  final http.Client _httpClient;

  SteamDiscoveryService({http.Client? httpClient})
      : _httpClient = httpClient ?? http.Client();

  /// Detects Steam installation root directories on Windows, macOS, and Linux.
  Future<List<String>> detectSteamPaths({
    List<String>? customPaths,
    bool includeDefaultLocations = true,
  }) async {
    final home = Platform.environment['HOME'] ?? '';
    final candidates = <String>{
      ...?customPaths,
      if (includeDefaultLocations && Platform.isWindows) ...[
        r'C:\Program Files (x86)\Steam',
        r'C:\Program Files\Steam',
      ],
      if (includeDefaultLocations && Platform.isMacOS && home.isNotEmpty) ...[
        p.join(home, 'Library', 'Application Support', 'Steam'),
      ],
      if (includeDefaultLocations && Platform.isLinux && home.isNotEmpty) ...[
        p.join(home, '.steam', 'steam'),
        p.join(home, '.local', 'share', 'Steam'),
        p.join(home, '.var', 'app', 'com.valvesoftware.Steam', '.local', 'share', 'Steam'),
      ],
    };

    // Best-effort check of Windows Registry for custom Steam install location.
    if (includeDefaultLocations && Platform.isWindows) {
      for (final regKey in [
        r'HKCU\Software\Valve\Steam',
        r'HKLM\SOFTWARE\WOW6432Node\Valve\Steam',
      ]) {
        try {
          final result = await Process.run(
            'reg',
            ['query', regKey, '/v', 'SteamPath'],
          );
          if (result.exitCode == 0) {
            final match = RegExp(r'SteamPath\s+REG_SZ\s+(.+)')
                .firstMatch(result.stdout.toString());
            if (match != null) {
              candidates.add(p.normalize(match.group(1)!.trim()));
            }
          }
        } catch (_) {
          // Ignore registry read failures.
        }
      }
    }

    final existing = <String>[];
    for (final path in candidates) {
      final dir = Directory(path);
      if (await dir.exists()) {
        final steamApps = Directory(p.join(path, 'steamapps'));
        if (await steamApps.exists()) {
          existing.add(p.normalize(path));
        }
      }
    }
    return existing;
  }

  /// Reads `steamapps/libraryfolders.vdf` to locate all Steam library folders.
  Future<List<String>> discoverLibraryFolders(String steamRootPath) async {
    final libraries = <String>{};
    final defaultSteamApps = Directory(p.join(steamRootPath, 'steamapps'));
    if (await defaultSteamApps.exists()) {
      libraries.add(p.normalize(steamRootPath));
    }

    final vdfFile = File(p.join(steamRootPath, 'steamapps', 'libraryfolders.vdf'));
    if (!await vdfFile.exists()) {
      return libraries.toList();
    }

    try {
      final content = await vdfFile.readAsString();
      final parsed = VdfParser.parse(content);
      final root = _findCaseInsensitive(parsed, 'libraryfolders') ??
          _findCaseInsensitive(parsed, 'LibraryFolders');

      if (root is Map<String, dynamic>) {
        for (final entry in root.entries) {
          final val = entry.value;
          if (val is Map<String, dynamic>) {
            final pathVal = _findCaseInsensitive(val, 'path');
            if (pathVal is String && pathVal.isNotEmpty) {
              final normalized = p.normalize(pathVal.replaceAll(r'\\', r'\'));
              if (await Directory(p.join(normalized, 'steamapps')).exists()) {
                libraries.add(normalized);
              }
            }
          } else if (val is String &&
              int.tryParse(entry.key) != null &&
              val.isNotEmpty) {
            final normalized = p.normalize(val.replaceAll(r'\\', r'\'));
            if (await Directory(p.join(normalized, 'steamapps')).exists()) {
              libraries.add(normalized);
            }
          }
        }
      }
    } catch (_) {
      // Return whatever libraries were already found.
    }

    return libraries.toList();
  }

  /// Discovers installed games across all detected Steam libraries by parsing
  /// `appmanifest_*.acf`.
  Future<List<SteamDiscoveredGame>> discoverGames({
    List<String>? customSteamPaths,
    bool includeDefaultLocations = true,
  }) async {
    final steamRoots = await detectSteamPaths(
      customPaths: customSteamPaths,
      includeDefaultLocations: includeDefaultLocations,
    );
    final libraryDirs = <String>{};
    for (final root in steamRoots) {
      libraryDirs.addAll(await discoverLibraryFolders(root));
    }

    final gamesByAppId = <String, SteamDiscoveredGame>{};
    for (final libPath in libraryDirs) {
      final steamAppsDir = Directory(p.join(libPath, 'steamapps'));
      if (!await steamAppsDir.exists()) continue;

      await for (final entity in steamAppsDir.list()) {
        if (entity is! File) continue;
        final name = p.basename(entity.path).toLowerCase();
        if (!name.startsWith('appmanifest_') || !name.endsWith('.acf')) {
          continue;
        }

        final parsedGame = await parseAppManifest(entity, libPath);
        if (parsedGame != null) {
          gamesByAppId[parsedGame.appId] = parsedGame;
        }
      }
    }

    final games = gamesByAppId.values.toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return games;
  }

  Future<SteamDiscoveredGame?> parseAppManifest(
    File acfFile,
    String libraryPath,
  ) async {
    try {
      final content = await acfFile.readAsString();
      final parsed = VdfParser.parse(content);
      final appState = _findCaseInsensitive(parsed, 'AppState');
      if (appState is! Map<String, dynamic>) return null;

      final appId = _findCaseInsensitive(appState, 'appid')?.toString();
      final name = _findCaseInsensitive(appState, 'name')?.toString();
      final installDirName =
          _findCaseInsensitive(appState, 'installdir')?.toString();
      final stateFlagsRaw =
          _findCaseInsensitive(appState, 'StateFlags')?.toString();

      if (appId == null || name == null || installDirName == null) {
        return null;
      }

      // Skip Steamworks Common Redistributables (228980)
      if (appId == '228980') return null;

      final fullInstallDir =
          p.join(libraryPath, 'steamapps', 'common', installDirName);

      return SteamDiscoveredGame(
        appId: appId,
        name: name,
        installDir: p.normalize(fullInstallDir),
        stateFlags: int.tryParse(stateFlagsRaw ?? '') ?? 0,
        libraryPath: libraryPath,
      );
    } catch (_) {
      return null;
    }
  }

  /// Downloads and caches Steam cover artwork locally. Returns the cached
  /// file path or `null` if unavailable.
  Future<String?> cacheArtwork(String appId, Directory artworkDir) async {
    if (!await artworkDir.exists()) {
      await artworkDir.create(recursive: true);
    }
    final targetFile = File(p.join(artworkDir.path, 'steam_$appId.jpg'));
    if (await targetFile.exists() && await targetFile.length() > 0) {
      return targetFile.path;
    }

    final urls = [
      'https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/$appId/library_600x900_2x.jpg',
      'https://cdn.cloudflare.steamstatic.com/steam/apps/$appId/library_600x900.jpg',
      'https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/$appId/header.jpg',
    ];

    for (final url in urls) {
      try {
        final response = await _httpClient
            .get(Uri.parse(url))
            .timeout(const Duration(seconds: 6));
        if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
          await targetFile.writeAsBytes(response.bodyBytes);
          return targetFile.path;
        }
      } catch (_) {
        // Try next URL or return null if offline.
      }
    }
    return null;
  }

  static dynamic _findCaseInsensitive(Map<String, dynamic> map, String key) {
    final lower = key.toLowerCase();
    for (final entry in map.entries) {
      if (entry.key.toLowerCase() == lower) {
        return entry.value;
      }
    }
    return null;
  }
}
