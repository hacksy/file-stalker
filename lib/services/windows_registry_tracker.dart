import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../persistence/object_store.dart';

/// Lightweight watcher manager for Windows Registry keys.
///
/// By default (`onlyWhenActiveGame = true`), only watches keys belonging to
/// the currently active/selected game to avoid polling or holding handles on
/// many registry keys simultaneously.
class WindowsRegistryWatcher {
  bool onlyWhenActiveGame;
  Duration pollInterval;

  final Map<String, List<({String keyPath, Directory outputDir})>> _keysByRepo =
      {};
  final Map<String, String> _lastHashByKey = {};
  String? _activeRepositoryId;
  Timer? _timer;

  WindowsRegistryWatcher({
    this.onlyWhenActiveGame = true,
    this.pollInterval = const Duration(seconds: 10),
  });

  /// Returns `true` if keys registered to [repositoryId] should currently be
  /// watched given [onlyWhenActiveGame] and [activeRepositoryId].
  static bool shouldWatchRepository({
    required String repositoryId,
    required String? activeRepositoryId,
    required bool onlyWhenActiveGame,
  }) {
    if (!onlyWhenActiveGame) return true;
    return activeRepositoryId != null && repositoryId == activeRepositoryId;
  }

  void registerKey({
    required String repositoryId,
    required String keyPath,
    required Directory outputDir,
  }) {
    final normalized = WindowsRegistryTracker.normalizeKeyPath(keyPath);
    final list = _keysByRepo.putIfAbsent(repositoryId, () => []);
    if (!list.any((e) => e.keyPath.toLowerCase() == normalized.toLowerCase())) {
      list.add((keyPath: normalized, outputDir: outputDir));
    }
    _ensureTimer();
  }

  void unregisterRepository(String repositoryId) {
    _keysByRepo.remove(repositoryId);
    if (_keysByRepo.isEmpty) {
      stop();
    }
  }

  void setActiveRepository(String? repositoryId) {
    _activeRepositoryId = repositoryId;
  }

  List<String> get activeWatchedKeys {
    final out = <String>[];
    for (final entry in _keysByRepo.entries) {
      if (shouldWatchRepository(
        repositoryId: entry.key,
        activeRepositoryId: _activeRepositoryId,
        onlyWhenActiveGame: onlyWhenActiveGame,
      )) {
        out.addAll(entry.value.map((e) => e.keyPath));
      }
    }
    return out;
  }

  void _ensureTimer() {
    if (!WindowsRegistryTracker.isSupported || _timer != null) return;
    _timer = Timer.periodic(pollInterval, (_) => _pollOnce());
  }

  Future<void> _pollOnce() async {
    if (!WindowsRegistryTracker.isSupported) return;
    for (final entry in _keysByRepo.entries.toList()) {
      if (!shouldWatchRepository(
        repositoryId: entry.key,
        activeRepositoryId: _activeRepositoryId,
        onlyWhenActiveGame: onlyWhenActiveGame,
      )) {
        continue;
      }
      for (final target in entry.value) {
        try {
          final file = await WindowsRegistryTracker.exportKeyToFile(
            keyPath: target.keyPath,
            outputDir: target.outputDir,
          );
          final hash = await ObjectStore.computeFileHash(file);
          _lastHashByKey[target.keyPath] = hash;
        } catch (_) {
          // Registry key may not exist yet or be temporarily inaccessible.
        }
      }
    }
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  void dispose() {
    stop();
    _keysByRepo.clear();
    _lastHashByKey.clear();
  }
}

/// Windows-only helper for reading, exporting, and restoring Registry keys
/// (common for Unity/indie PC games that store saves under `HKCU\Software\...`).
///
/// Snapshots are serialized as deterministic JSON so SHA-256 hashing,
/// `FSZ1` compression, text diffs, branching, and restores work identically
/// to regular tracked files.
class WindowsRegistryTracker {
  WindowsRegistryTracker._();

  static bool get isSupported => Platform.isWindows;

  /// Reads the persisted `registryKey` field from a `.reg.json` snapshot file
  /// so registry watchers can be restored automatically after app restart.
  static Future<String?> readKeyPathFromFile(String filePath) async {
    try {
      final file = File(filePath);
      if (!await file.exists()) return null;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map<String, dynamic> && decoded['registryKey'] is String) {
        final key = (decoded['registryKey'] as String).trim();
        return key.isEmpty ? null : key;
      }
    } catch (_) {
      // Ignore unreadable or malformed files.
    }
    return null;
  }

  /// Normalizes a registry path prefix (e.g. `HKEY_CURRENT_USER\...` -> `HKCU\...`).
  static String normalizeKeyPath(String keyPath) {
    var trimmed = keyPath.trim();
    if (trimmed.toUpperCase().startsWith(r'HKEY_CURRENT_USER\')) {
      trimmed = r'HKCU\' + trimmed.substring(r'HKEY_CURRENT_USER\'.length);
    } else if (trimmed.toUpperCase().startsWith(r'HKEY_LOCAL_MACHINE\')) {
      trimmed = r'HKLM\' + trimmed.substring(r'HKEY_LOCAL_MACHINE\'.length);
    }
    return trimmed;
  }

  /// Parses `reg query <key> /s` stdout into a deterministic map of
  /// `subkey -> { valueName -> { type, data } }`.
  static Map<String, Map<String, Map<String, String>>> parseRegQueryOutput(
    String stdout,
  ) {
    final result = <String, Map<String, Map<String, String>>>{};
    String? currentKey;

    for (final rawLine in const LineSplitter().convert(stdout)) {
      final line = rawLine.trimRight();
      if (line.trim().isEmpty) continue;

      if (!line.startsWith(' ') && !line.startsWith('\t')) {
        currentKey = line.trim();
        result.putIfAbsent(currentKey, () => <String, Map<String, String>>{});
        continue;
      }

      if (currentKey == null) continue;
      final match = RegExp(
        r'^\s+(.+?)\s{2,}(REG_[A-Z_]+)\s{2,}(.*)$',
      ).firstMatch(line);
      if (match != null) {
        final name = match.group(1)!.trim();
        final type = match.group(2)!.trim();
        final data = match.group(3)!.trim();
        result[currentKey]![name] = {'type': type, 'data': data};
      }
    }

    // Sort keys and value names deterministically so identical states yield the
    // exact same SHA-256 hash.
    final sorted = <String, Map<String, Map<String, String>>>{};
    final keyNames = result.keys.toList()..sort();
    for (final k in keyNames) {
      final values = result[k]!;
      final sortedValues = <String, Map<String, String>>{};
      final vNames = values.keys.toList()..sort();
      for (final vn in vNames) {
        sortedValues[vn] = values[vn]!;
      }
      sorted[k] = sortedValues;
    }
    return sorted;
  }

  /// Exports a Windows registry key to a deterministic `.reg.json` file under
  /// [outputDir] so File Stalker can track it like a normal file.
  ///
  /// Throws [UnsupportedError] on non-Windows platforms.
  static Future<File> exportKeyToFile({
    required String keyPath,
    required Directory outputDir,
  }) async {
    if (!isSupported) {
      throw UnsupportedError(
        'Windows Registry tracking is only supported on Windows.',
      );
    }

    final normalized = normalizeKeyPath(keyPath);
    final res = await Process.run('reg', ['query', normalized, '/s']);
    if (res.exitCode != 0) {
      throw ProcessException(
        'reg',
        ['query', normalized, '/s'],
        res.stderr.toString().trim(),
        res.exitCode,
      );
    }

    final parsed = parseRegQueryOutput(res.stdout.toString());
    final payload = {
      'registryKey': normalized,
      'entries': parsed,
    };

    await outputDir.create(recursive: true);
    final shortHash = ObjectStore.computeStringHash(normalized).substring(0, 10);
    final safeName = normalized
        .replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_')
        .replaceAll(RegExp(r'_+'), '_');
    final file = File(p.join(outputDir.path, 'reg_${safeName}_$shortHash.reg.json'));
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(payload),
    );
    return file;
  }
}
