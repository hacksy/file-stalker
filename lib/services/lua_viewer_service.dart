import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../domain/models/game.dart';
import '../domain/models/lua_viewer.dart';
import '../domain/models/snapshot.dart';
import '../persistence/object_store.dart';

/// Manages optional `.lua` snapshot viewer scripts stored in `<appData>/viewers/`.
///
/// Scripts are matched fast using a game's `viewerKey` (e.g. `steam:1245620`
/// for Steam games, or a deterministic `hash:<sha256-prefix>` / custom key for
/// ROMs and non-Steam games). Execution is strictly on-demand inside the
/// snapshot previewer—never automatically on startup.
class LuaViewerService {
  final Directory viewersDir;

  LuaViewerService(this.viewersDir);

  Future<void> ensureInitialized() async {
    if (!await viewersDir.exists()) {
      await viewersDir.create(recursive: true);
    }
  }

  /// Computes the canonical `viewerKey` used to match a [Game] to a Lua script.
  ///
  /// Priority:
  /// 1. Explicit `game.viewerKey` if configured.
  /// 2. For Steam games: `steam:<appId>`.
  /// 3. For non-Steam/ROM entries with snapshot files: `hash:<first-12-sha256>`.
  /// 4. Fallback slug hash: `custom:<slug>-<8-char-hash>`.
  static String computeViewerKey(Game game, {Snapshot? snapshot}) {
    if (game.viewerKey != null && game.viewerKey!.trim().isNotEmpty) {
      return game.viewerKey!.trim();
    }
    if (game.provider == GameProviderType.steam && game.providerId.isNotEmpty) {
      return 'steam:${game.providerId}';
    }
    if (snapshot != null && snapshot.fileTree.isNotEmpty) {
      final firstHash = snapshot.fileTree.first.sha256Hash;
      if (firstHash.length >= 12) {
        return 'hash:${firstHash.substring(0, 12).toLowerCase()}';
      }
    }
    final slug = game.name
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    final shortHash = ObjectStore.computeStringHash(game.id).substring(0, 8);
    return 'custom:${slug.isEmpty ? 'game' : slug}-$shortHash';
  }

  /// Returns all candidate keys for matching [game] and optional [snapshot].
  static List<String> candidateKeysFor(Game game, {Snapshot? snapshot}) {
    final keys = <String>[
      if (game.viewerKey != null && game.viewerKey!.trim().isNotEmpty)
        game.viewerKey!.trim(),
      if (game.provider == GameProviderType.steam) 'steam:${game.providerId}',
      if (game.providerId.isNotEmpty) game.providerId,
      computeViewerKey(game, snapshot: snapshot),
    ];
    if (snapshot != null) {
      for (final f in snapshot.fileTree) {
        if (f.sha256Hash.length >= 12) {
          keys.add('hash:${f.sha256Hash.substring(0, 12).toLowerCase()}');
          keys.add(f.sha256Hash.substring(0, 12).toLowerCase());
        }
      }
    }
    return keys.toSet().toList();
  }

  /// Lists all `.lua` viewer scripts in [viewersDir] and parses header tags:
  /// - `-- @name <Display Name>`
  /// - `-- @viewer_key <key>` or `-- @viewer_keys <k1, k2, ...>`
  /// - `-- @description <text>`
  Future<List<LuaViewerScript>> listScripts() async {
    await ensureInitialized();
    final scripts = <LuaViewerScript>[];

    await for (final entity in viewersDir.list()) {
      if (entity is! File) continue;
      if (p.extension(entity.path).toLowerCase() != '.lua') continue;
      scripts.add(await parseScriptMetadata(entity));
    }

    scripts.sort(
      (a, b) => a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()),
    );
    return scripts;
  }

  /// Copies a user-selected `.lua` script file into [viewersDir].
  Future<LuaViewerScript> importScript(String sourcePath) async {
    await ensureInitialized();
    final src = File(sourcePath);
    final fileName = p.basename(sourcePath);
    final dest = File(p.join(viewersDir.path, fileName));
    await src.copy(dest.path);
    return parseScriptMetadata(dest);
  }

  Future<LuaViewerScript> parseScriptMetadata(File file) async {
    final content = await file.readAsString();
    final fileName = p.basename(file.path);
    String? displayName;
    String? description;
    final keys = <String>{};

    for (final rawLine in const LineSplitter().convert(content).take(40)) {
      final line = rawLine.trim();
      final nameMatch = RegExp(r'^--\s*@name\s+(.+)$').firstMatch(line);
      if (nameMatch != null) {
        displayName = nameMatch.group(1)!.trim();
      }
      final descMatch = RegExp(r'^--\s*@description\s+(.+)$').firstMatch(line);
      if (descMatch != null) {
        description = descMatch.group(1)!.trim();
      }
      final singleKey = RegExp(r'^--\s*@viewer_key\s+(.+)$').firstMatch(line);
      if (singleKey != null) {
        keys.add(singleKey.group(1)!.trim());
      }
      final multiKey = RegExp(r'^--\s*@viewer_keys\s+(.+)$').firstMatch(line);
      if (multiKey != null) {
        for (final k in multiKey.group(1)!.split(',')) {
          final trimmed = k.trim();
          if (trimmed.isNotEmpty) keys.add(trimmed);
        }
      }
    }

    return LuaViewerScript(
      path: file.path,
      fileName: fileName,
      displayName: displayName ?? p.basenameWithoutExtension(fileName),
      viewerKeys: keys.toList(),
      description: description,
    );
  }

  /// Finds the first `.lua` script matching [game] / [snapshot] by `viewerKey`
  /// or hash filename.
  Future<({LuaViewerScript script, String matchedKey})?> matchScriptForGame(
    Game game, {
    Snapshot? snapshot,
  }) async {
    final scripts = await listScripts();
    final candidates = candidateKeysFor(game, snapshot: snapshot);

    for (final script in scripts) {
      for (final candidate in candidates) {
        if (script.matchesAnyKey([candidate])) {
          return (script: script, matchedKey: candidate);
        }
      }
    }
    return null;
  }

  /// Executes [script] strictly on demand for [snapshot].
  ///
  /// Passes global filename, object-store blob path, raw/text content (up to
  /// 64 KB for text files), and full file list via `FILE_STALKER_*` env vars.
  ///
  /// Uses system `lua` / `lua5.4` / `luajit` if available on desktop, and
  /// otherwise falls back cleanly to a safe pure-Dart Lua table parser so
  /// previews work cross-platform (including Android) with zero native deps.
  Future<LuaViewerResult> runViewerScript({
    required LuaViewerScript script,
    required Game game,
    required Snapshot snapshot,
    required String matchedKey,
    SnapshotViewerInput? input,
    ObjectStore? objectStore,
  }) async {
    final scriptText = await File(script.path).readAsString();
    final builtInput = input ??
        await buildViewerInput(
          game: game,
          snapshot: snapshot,
          viewerKey: matchedKey,
          objectStore: objectStore,
        );

    final env = <String, String>{
      'FILE_STALKER_GAME_NAME': builtInput.gameName,
      'FILE_STALKER_VIEWER_KEY': builtInput.viewerKey,
      'FILE_STALKER_SNAPSHOT_ID': builtInput.snapshotId,
      'FILE_STALKER_SNAPSHOT_MSG': snapshot.message ?? '',
      'FILE_STALKER_FILENAME': builtInput.primaryFileName ?? '',
      'FILE_STALKER_FILE_PATH': builtInput.primaryFilePath ?? '',
      'FILE_STALKER_FILE_CONTENT': builtInput.primaryFileText ?? '',
      'FILE_STALKER_FILE_COUNT': snapshot.fileTree.length.toString(),
      'FILE_STALKER_FILES_JSON': jsonEncode(builtInput.files),
    };

    // 1. Try native Lua runtime on desktop platforms if installed.
    if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
      final stdout = await _tryRunSystemLua(script.path, env);
      if (stdout != null && stdout.trim().isNotEmpty) {
        final trimmed = stdout.trim();
        if (trimmed.startsWith('{')) {
          try {
            final decoded = jsonDecode(trimmed);
            if (decoded is Map<String, dynamic>) {
              return _resultFromMap(
                decoded,
                scriptFileName: script.fileName,
                matchedKey: matchedKey,
                engineUsed: 'lua',
                input: builtInput,
              );
            }
          } catch (_) {
            // Fall through to table parser.
          }
        }
      }
    }

    // 2. Safe built-in pure-Dart Lua table parser fallback.
    final parsed = parseLuaReturnTable(scriptText);
    return _resultFromMap(
      parsed,
      scriptFileName: script.fileName,
      matchedKey: matchedKey,
      engineUsed: 'builtin-lua-table',
      input: builtInput,
    );
  }

  /// Builds the global [SnapshotViewerInput] (filename, blob path, bytes, and
  /// safe UTF-8 text preview up to 64 KB) passed to Lua or Dart previewers.
  static Future<SnapshotViewerInput> buildViewerInput({
    required Game game,
    required Snapshot snapshot,
    required String viewerKey,
    ObjectStore? objectStore,
    int maxTextBytes = 65536,
  }) async {
    final files = <Map<String, dynamic>>[];
    String? primaryName;
    String? primaryPath;
    List<int>? primaryBytes;
    String? primaryText;

    for (final entry in snapshot.fileTree) {
      String? objPath;
      if (objectStore != null) {
        final candidate = objectStore.objectPathForHash(entry.sha256Hash);
        if (await File(candidate).exists()) {
          objPath = candidate;
        }
      }
      final fileMap = entry.toJson()..['objectPath'] = objPath;
      files.add(fileMap);

      if (primaryName == null) {
        primaryName = entry.fileName;
        primaryPath = objPath ?? entry.originalPath;
        if (objPath != null) {
          final file = File(objPath);
          final len = await file.length();
          if (len <= maxTextBytes) {
            final bytes = await file.readAsBytes();
            primaryBytes = bytes;
            try {
              primaryText = utf8.decode(bytes);
            } catch (_) {
              // Binary file; leave primaryText null.
            }
          }
        }
      }
    }

    return SnapshotViewerInput(
      gameName: game.name,
      viewerKey: viewerKey,
      snapshotId: snapshot.id,
      primaryFileName: primaryName,
      primaryFilePath: primaryPath,
      primaryFileBytes: primaryBytes,
      primaryFileText: primaryText,
      files: files,
    );
  }

  Future<String?> _tryRunSystemLua(
    String scriptPath,
    Map<String, String> environment,
  ) async {
    for (final bin in const ['lua', 'lua5.4', 'luajit']) {
      try {
        final res = await Process.run(
          bin,
          [scriptPath],
          environment: environment,
        ).timeout(const Duration(seconds: 4));
        if (res.exitCode == 0) {
          return res.stdout.toString();
        }
      } catch (_) {
        // Binary not available or failed; try next candidate.
      }
    }
    return null;
  }

  /// Extracts a simple Lua `return { ... }` metadata table into a Dart map.
  ///
  /// Supports:
  /// - `title = "..."`, `subtitle = "..."`, `summary = "..."`, `thumbnail = "..."`
  /// - `icons = { "sword", "shield" }`
  /// - `details = { ["Hearts"] = "16", level = "50" }`
  /// - `links = { { label = "Wiki", url = "https://..." } }`
  static Map<String, dynamic> parseLuaReturnTable(String source) {
    final result = <String, dynamic>{};

    final returnIdx = source.indexOf('return');
    if (returnIdx == -1) return result;
    final openBrace = source.indexOf('{', returnIdx);
    if (openBrace == -1) return result;
    final body = _extractBalancedBraces(source, openBrace);
    if (body == null) return result;

    // Simple string fields
    for (final field in const ['title', 'subtitle', 'summary', 'thumbnail', 'previewFile']) {
      final m = RegExp(
        '$field\\s*=\\s*"((?:[^"\\\\]|\\\\.)*)"',
      ).firstMatch(body);
      if (m != null) {
        result[field] = m.group(1)!.replaceAll(r'\"', '"');
      }
    }

    // icons = { "a", "b" }
    final iconsIdx = body.indexOf('icons');
    if (iconsIdx != -1) {
      final braceStart = body.indexOf('{', iconsIdx);
      if (braceStart != -1) {
        final iconsBody = _extractBalancedBraces(body, braceStart);
        if (iconsBody != null) {
          result['icons'] = RegExp(r'"((?:[^"\\]|\\.)*)"')
              .allMatches(iconsBody)
              .map((m) => m.group(1)!)
              .toList();
        }
      }
    }

    // details = { ["Key"] = "Val", key2 = "Val2" }
    final detailsIdx = body.indexOf('details');
    if (detailsIdx != -1) {
      final braceStart = body.indexOf('{', detailsIdx);
      if (braceStart != -1) {
        final detailsBody = _extractBalancedBraces(body, braceStart);
        if (detailsBody != null) {
          final map = <String, String>{};
          for (final m in RegExp(
            r'\[\s*"([^"]+)"\s*\]\s*=\s*"((?:[^"\\]|\\.)*)"',
          ).allMatches(detailsBody)) {
            map[m.group(1)!] = m.group(2)!;
          }
          for (final m in RegExp(
            r'(?:^|[,\n])\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*"((?:[^"\\]|\\.)*)"',
          ).allMatches(detailsBody)) {
            map[m.group(1)!] = m.group(2)!;
          }
          result['details'] = map;
        }
      }
    }

    // links = { { label = "Wiki", url = "https://..." }, ... }
    final linksIdx = body.indexOf('links');
    if (linksIdx != -1) {
      final braceStart = body.indexOf('{', linksIdx);
      if (braceStart != -1) {
        final linksBody = _extractBalancedBraces(body, braceStart);
        if (linksBody != null) {
          final links = <Map<String, String>>[];
          for (final entry in RegExp(r'\{([^{}]+)\}').allMatches(linksBody)) {
            final block = entry.group(1)!;
            final label = RegExp(r'label\s*=\s*"([^"]+)"').firstMatch(block)?.group(1);
            final url = RegExp(r'url\s*=\s*"([^"]+)"').firstMatch(block)?.group(1);
            if (label != null && url != null) {
              links.add({'label': label, 'url': url});
            }
          }
          result['links'] = links;
        }
      }
    }

    return result;
  }

  static String? _extractBalancedBraces(String text, int openIndex) {
    var depth = 0;
    for (var i = openIndex; i < text.length; i++) {
      final c = text[i];
      if (c == '{') {
        depth++;
      } else if (c == '}') {
        depth--;
        if (depth == 0) {
          return text.substring(openIndex + 1, i);
        }
      }
    }
    return null;
  }

  LuaViewerResult _resultFromMap(
    Map<String, dynamic> map, {
    required String scriptFileName,
    required String matchedKey,
    required String engineUsed,
    SnapshotViewerInput? input,
  }) {
    final icons = ((map['icons'] as List?) ?? const [])
        .map((e) => e.toString())
        .toList();

    final details = <String, String>{};
    if (map['details'] is Map) {
      (map['details'] as Map).forEach((k, v) {
        details[k.toString()] = v.toString();
      });
    }

    final links = <LuaViewerLink>[];
    if (map['links'] is List) {
      for (final item in map['links'] as List) {
        if (item is Map && item['label'] != null && item['url'] != null) {
          links.add(LuaViewerLink(
            label: item['label'].toString(),
            url: item['url'].toString(),
          ));
        }
      }
    }

    final previewFile = map['previewFile']?.toString();
    String? thumbPath = map['thumbnail']?.toString();
    // If previewFile (or thumbnail) matches a filename inside the snapshot,
    // resolve it directly to the immutable object-store blob path so e.g. a
    // password screenshot stored in the snapshot renders immediately.
    if (input != null && (thumbPath == null || thumbPath.isEmpty) && previewFile != null) {
      for (final f in input.files) {
        if ((f['fileName'] as String?)?.toLowerCase() == previewFile.toLowerCase()) {
          thumbPath = f['objectPath'] as String?;
          break;
        }
      }
    }

    final widgetTree = map['widget'] is Map
        ? (map['widget'] as Map).map((k, v) => MapEntry(k.toString(), v))
        : (map['layout'] is Map
            ? (map['layout'] as Map).map((k, v) => MapEntry(k.toString(), v))
            : null);

    return LuaViewerResult(
      scriptFileName: scriptFileName,
      matchedKey: matchedKey,
      title: map['title']?.toString(),
      subtitle: map['subtitle']?.toString(),
      summary: map['summary']?.toString(),
      thumbnailPath: thumbPath,
      previewFile: previewFile,
      icons: icons,
      details: details,
      links: links,
      widgetTree: widgetTree,
      engineUsed: engineUsed,
    );
  }
}
