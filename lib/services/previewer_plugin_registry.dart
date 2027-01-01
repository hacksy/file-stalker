import 'dart:io';

import '../domain/models/game.dart';
import '../domain/models/lua_viewer.dart';
import '../domain/models/snapshot.dart';
import '../persistence/object_store.dart';
import 'dart_viewer_registry.dart';
import 'lua_viewer_service.dart';

enum PreviewerPluginKind { dart, lua }

/// Unified descriptor for either a Dart or Lua snapshot previewer plugin.
class PreviewerPluginInfo {
  final String id;
  final String displayName;
  final PreviewerPluginKind kind;
  final List<String> viewerKeys;
  final String? description;
  final String? sourcePath;
  final bool enabled;

  const PreviewerPluginInfo({
    required this.id,
    required this.displayName,
    required this.kind,
    this.viewerKeys = const [],
    this.description,
    this.sourcePath,
    this.enabled = true,
  });
}

/// Plugin-style registry unifying both hot-loaded `.lua` scripts from
/// `<appData>/viewers/` and compiled Dart snapshot previewers.
class PreviewerPluginRegistry {
  final LuaViewerService luaService;
  final DartViewerRegistry dartRegistry;
  final Set<String> _disabledIds = {};

  PreviewerPluginRegistry({
    required this.luaService,
    required this.dartRegistry,
  });

  String get viewersDirectoryPath => luaService.viewersDir.path;

  bool isEnabled(String pluginId) => !_disabledIds.contains(pluginId);

  void setEnabled(String pluginId, bool enabled) {
    if (enabled) {
      _disabledIds.remove(pluginId);
    } else {
      _disabledIds.add(pluginId);
    }
  }

  Future<List<PreviewerPluginInfo>> listPlugins() async {
    final result = <PreviewerPluginInfo>[];

    final luaScripts = await luaService.listScripts();
    for (final s in luaScripts) {
      final id = 'lua:${s.fileName}';
      result.add(PreviewerPluginInfo(
        id: id,
        displayName: s.displayName,
        kind: PreviewerPluginKind.lua,
        viewerKeys: s.viewerKeys,
        description: s.description,
        sourcePath: s.path,
        enabled: isEnabled(id),
      ));
    }

    for (final d in dartRegistry.viewers) {
      final id = 'dart:${d.id}';
      result.add(PreviewerPluginInfo(
        id: id,
        displayName: d.displayName,
        kind: PreviewerPluginKind.dart,
        viewerKeys: d.viewerKeys,
        enabled: isEnabled(id),
      ));
    }

    return result;
  }

  /// Runs the highest-priority **enabled** plugin matching [game] / [snapshot]:
  /// 1. Key-specific enabled `.lua` plugin
  /// 2. Key-specific enabled Dart plugin
  /// 3. Universal enabled Dart fallback (e.g., screenshot auto-previewer)
  Future<LuaViewerResult?> matchAndRun({
    required Game game,
    required Snapshot snapshot,
    ObjectStore? objectStore,
  }) async {
    final viewerKey = LuaViewerService.computeViewerKey(
      game,
      snapshot: snapshot,
    );
    final input = await LuaViewerService.buildViewerInput(
      game: game,
      snapshot: snapshot,
      viewerKey: viewerKey,
      objectStore: objectStore,
    );

    // 1. Enabled Lua plugins matching candidate keys
    final luaScripts = await luaService.listScripts();
    final candidates = LuaViewerService.candidateKeysFor(
      game,
      snapshot: snapshot,
    );
    for (final script in luaScripts) {
      if (!isEnabled('lua:${script.fileName}')) continue;
      for (final candidate in candidates) {
        if (script.matchesAnyKey([candidate])) {
          return luaService.runViewerScript(
            script: script,
            game: game,
            snapshot: snapshot,
            matchedKey: candidate,
            input: input,
            objectStore: objectStore,
          );
        }
      }
    }

    // 2. Enabled key-specific Dart plugins
    for (final d in dartRegistry.viewers.where((v) => v.viewerKeys.isNotEmpty)) {
      if (!isEnabled('dart:${d.id}')) continue;
      if (d.matches(viewerKey, input)) {
        final res = await d.preview(input);
        if (res != null) return res;
      }
    }

    // 3. Enabled universal Dart fallback plugins (e.g., screenshot viewer)
    for (final d in dartRegistry.viewers.where((v) => v.viewerKeys.isEmpty)) {
      if (!isEnabled('dart:${d.id}')) continue;
      final res = await d.preview(input);
      if (res != null) return res;
    }

    // 4. Default fallback: show the game's cover image if available.
    if (game.coverImagePath != null &&
        game.coverImagePath!.isNotEmpty &&
        await File(game.coverImagePath!).exists()) {
      return LuaViewerResult(
        scriptFileName: 'default_game_cover',
        matchedKey: viewerKey,
        title: game.name,
        subtitle: snapshot.message ?? 'Snapshot ${snapshot.id.substring(0, 8)}',
        thumbnailPath: game.coverImagePath,
        engineUsed: 'default-cover',
      );
    }

    return null;
  }
}
