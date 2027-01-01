import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../domain/models/game_profile.dart';
import 'pattern_matcher.dart';

/// Resolved branch prefill suggestions produced from a [GameBranchProfile].
class GameBranchPrefill {
  final String name;
  final String? description;
  final List<String> resolvedPaths;
  final List<String> existingPaths;
  final List<String> excludePatterns;
  final List<String> registryKeys;
  final bool isDirectory;

  const GameBranchPrefill({
    required this.name,
    this.description,
    required this.resolvedPaths,
    required this.existingPaths,
    required this.excludePatterns,
    required this.registryKeys,
    required this.isDirectory,
  });
}

/// Resolved prefill suggestions produced from a matching [GameProfileEntry].
class GameProfilePrefill {
  final GameProfileEntry profile;
  final List<String> tags;
  final List<String> resolvedPaths;
  final List<String> existingPaths;
  final List<String> excludePatterns;
  final List<String> registryKeys;
  final List<GameBranchPrefill> branches;
  final bool isDirectory;

  const GameProfilePrefill({
    required this.profile,
    required this.tags,
    required this.resolvedPaths,
    required this.existingPaths,
    required this.excludePatterns,
    required this.registryKeys,
    this.branches = const [],
    required this.isDirectory,
  });
}

/// Standalone, extensible JSON database for per-game tracking profiles stored
/// at `<appDataDir>/profiles/game_profiles.json`.
///
/// Intentionally separate from both `database.sqlite` and the Lua/Dart
/// previewer plugin system so game configs can be edited, shared, and extended
/// independently.
class GameProfileDatabaseService {
  final Directory profilesDir;
  List<GameProfileEntry> _profiles = [];
  bool _loaded = false;

  GameProfileDatabaseService(this.profilesDir);

  File get databaseFile => File(p.join(profilesDir.path, 'game_profiles.json'));

  List<GameProfileEntry> get profiles => List.unmodifiable(_profiles);

  Future<void> load() async {
    await profilesDir.create(recursive: true);
    if (!await databaseFile.exists()) {
      _profiles = List<GameProfileEntry>.from(GameProfileEntry.builtInProfiles);
      await _save();
      _loaded = true;
      return;
    }

    try {
      final raw = await databaseFile.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic> && decoded['profiles'] is List) {
        _profiles = (decoded['profiles'] as List)
            .whereType<Map<String, dynamic>>()
            .map(GameProfileEntry.fromJson)
            .toList();
      } else {
        _profiles = List<GameProfileEntry>.from(
          GameProfileEntry.builtInProfiles,
        );
      }
    } catch (_) {
      _profiles = List<GameProfileEntry>.from(GameProfileEntry.builtInProfiles);
    }
    _loaded = true;
  }

  Future<void> _ensureLoaded() async {
    if (!_loaded) await load();
  }

  Future<void> _save() async {
    await profilesDir.create(recursive: true);
    final payload = {
      'version': 1,
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
      'profiles': _profiles.map((e) => e.toJson()).toList(),
    };
    await databaseFile.writeAsString(
      const JsonEncoder.withIndent('  ').convert(payload),
    );
  }

  Future<GameProfileEntry?> findBySteamAppId(String appId) async {
    await _ensureLoaded();
    final trimmed = appId.trim();
    return _profiles.where((e) => e.steamAppId == trimmed).firstOrNull;
  }

  Future<GameProfileEntry?> findByName(String name) async {
    await _ensureLoaded();
    final lower = name.trim().toLowerCase();
    return _profiles.where((e) => e.name.toLowerCase() == lower).firstOrNull;
  }

  Future<void> upsertProfile(GameProfileEntry entry) async {
    await _ensureLoaded();
    final idx = _profiles.indexWhere((e) => e.id == entry.id);
    if (idx >= 0) {
      _profiles[idx] = entry;
    } else {
      _profiles.add(entry);
    }
    await _save();
  }

  Future<int> importFromFile(String sourcePath) async {
    await _ensureLoaded();
    final content = await File(sourcePath).readAsString();
    final decoded = jsonDecode(content);
    var count = 0;
    if (decoded is Map<String, dynamic> && decoded['profiles'] is List) {
      for (final item in decoded['profiles'] as List) {
        if (item is Map<String, dynamic>) {
          final entry = GameProfileEntry.fromJson(item);
          await upsertProfile(entry);
          count++;
        }
      }
    }
    return count;
  }

  Future<File> exportToFile(String destinationPath) async {
    await _ensureLoaded();
    final file = File(destinationPath);
    await file.parent.create(recursive: true);
    final payload = {
      'version': 1,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'profiles': _profiles.map((e) => e.toJson()).toList(),
    };
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(payload),
    );
    return file;
  }

  /// Resolves OS-specific and architecture-specific paths and branches so
  /// adding a matching Steam/manual game can prefill tags, per-branch files,
  /// exclusions, and Windows Registry keys automatically.
  Future<GameProfilePrefill> buildPrefill(
    GameProfileEntry profile, {
    String? osTag,
    String? architecture,
    Map<String, String>? environment,
  }) async {
    final tag = osTag ?? PatternMatcher.currentPlatformTag;
    final platformCfg = profile.forPlatform(tag);

    final archOk = platformCfg == null ||
        platformCfg.matchesArchitecture(architecture);

    final resolved = <String>[];
    final existing = <String>[];
    if (platformCfg != null && archOk) {
      for (final template in platformCfg.savePaths) {
        final path = PatternMatcher.resolvePathTemplate(
          template,
          environment: environment,
        );
        resolved.add(path);
        final exists = platformCfg.isDirectory
            ? await Directory(path).exists()
            : await File(path).exists();
        if (exists) existing.add(path);
      }
    }

    // Collect matching branches from both top-level profile and platform config.
    final rawBranches = <GameBranchProfile>[
      ...profile.branches,
      if (platformCfg != null && archOk) ...platformCfg.branches,
    ];
    final branchPrefills = <GameBranchPrefill>[];
    for (final bp in rawBranches) {
      if (!bp.matchesEnvironment(osTag: tag, architecture: architecture)) {
        continue;
      }
      final bResolved = <String>[];
      final bExisting = <String>[];
      for (final template in bp.savePaths) {
        final path = PatternMatcher.resolvePathTemplate(
          template,
          environment: environment,
        );
        bResolved.add(path);
        final exists = bp.isDirectory
            ? await Directory(path).exists()
            : await File(path).exists();
        if (exists) bExisting.add(path);
      }
      branchPrefills.add(GameBranchPrefill(
        name: bp.name,
        description: bp.description,
        resolvedPaths: bResolved,
        existingPaths: bExisting,
        excludePatterns: bp.excludePatterns,
        registryKeys: bp.registryKeys,
        isDirectory: bp.isDirectory,
      ));
    }

    return GameProfilePrefill(
      profile: profile,
      tags: profile.tags,
      resolvedPaths: resolved,
      existingPaths: existing,
      excludePatterns: (platformCfg != null && archOk)
          ? platformCfg.excludePatterns
          : const [],
      registryKeys: (platformCfg != null && archOk)
          ? platformCfg.registryKeys
          : const [],
      branches: branchPrefills,
      isDirectory: platformCfg?.isDirectory ?? true,
    );
  }
}
