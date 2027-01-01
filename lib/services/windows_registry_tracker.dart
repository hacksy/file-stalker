import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../persistence/object_store.dart';
import 'pattern_matcher.dart';

/// Lightweight watcher manager for Windows Registry keys.
///
/// By default (`onlyWhenActiveGame = true`), only watches keys belonging to
/// the currently active/selected game to avoid polling or holding handles on
/// many registry keys simultaneously.
///
/// Keys that do not exist yet are tracked as empty states and re-checked every
/// [missingKeyRetryInterval] (1 minute by default) while the game is active.
class WindowsRegistryWatcher {
  bool onlyWhenActiveGame;
  Duration pollInterval;
  Duration missingKeyRetryInterval;

  final FutureOr<void> Function(
    String repositoryId,
    String keyPath,
    File file,
  )? onKeyChanged;

  final Map<String, List<({String keyPath, Directory outputDir, List<String> includeValues, List<String> excludeValues})>>
      _keysByRepo = {};
  final Map<String, String> _lastHashByKey = {};
  final Map<String, bool> _keyExists = {};
  final Map<String, DateTime> _lastMissingCheck = {};
  String? _activeRepositoryId;
  Timer? _timer;

  WindowsRegistryWatcher({
    this.onlyWhenActiveGame = true,
    this.pollInterval = const Duration(seconds: 10),
    this.missingKeyRetryInterval = const Duration(minutes: 1),
    this.onKeyChanged,
  });

  bool isKeyMissing(String keyPath) =>
      _keyExists[WindowsRegistryTracker.normalizeKeyPath(keyPath)] == false;

  /// Returns `true` if a missing key is due for its 1-minute retry check.
  bool shouldRetryMissingKey(String keyPath, {DateTime? now}) {
    final normalized = WindowsRegistryTracker.normalizeKeyPath(keyPath);
    if (_keyExists[normalized] != false) return true;
    final last = _lastMissingCheck[normalized];
    if (last == null) return true;
    return (now ?? DateTime.now().toUtc()).difference(last) >=
        missingKeyRetryInterval;
  }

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
    List<String> includeValues = const [],
    List<String> excludeValues = const [],
  }) {
    final normalized = WindowsRegistryTracker.normalizeKeyPath(keyPath);
    final list = _keysByRepo.putIfAbsent(repositoryId, () => []);
    final idx = list.indexWhere(
      (e) => e.keyPath.toLowerCase() == normalized.toLowerCase(),
    );
    final entry = (
      keyPath: normalized,
      outputDir: outputDir,
      includeValues: includeValues,
      excludeValues: excludeValues,
    );
    if (idx >= 0) {
      list[idx] = entry;
    } else {
      list.add(entry);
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
    await pollOnce();
  }

  /// Runs a single poll pass across active watched keys.
  ///
  /// When a missing key is detected as created (`exists: false` -> `true`),
  /// it clears the 1-minute retry timer so subsequent checks resume in normal
  /// [pollInterval] mode and invokes [onKeyChanged].
  Future<void> pollOnce({
    DateTime? now,
    Future<File> Function({
      required String keyPath,
      required Directory outputDir,
      required List<String> includeValues,
      required List<String> excludeValues,
    })? exporter,
  }) async {
    final checkTime = now ?? DateTime.now().toUtc();
    final runExport = exporter ?? WindowsRegistryTracker.exportKeyToFile;
    for (final entry in _keysByRepo.entries.toList()) {
      if (!shouldWatchRepository(
        repositoryId: entry.key,
        activeRepositoryId: _activeRepositoryId,
        onlyWhenActiveGame: onlyWhenActiveGame,
      )) {
        continue;
      }
      for (final target in entry.value) {
        if (!shouldRetryMissingKey(target.keyPath, now: checkTime)) {
          continue;
        }
        try {
          final file = await runExport(
            keyPath: target.keyPath,
            outputDir: target.outputDir,
            includeValues: target.includeValues,
            excludeValues: target.excludeValues,
          );
          final wasMissing = _keyExists[target.keyPath] == false;
          final exists =
              await WindowsRegistryTracker.readExistsFromFile(file.path);
          _keyExists[target.keyPath] = exists;
          final hash = await ObjectStore.computeFileHash(file);
          final previousHash = _lastHashByKey[target.keyPath];
          _lastHashByKey[target.keyPath] = hash;

          if (!exists) {
            _lastMissingCheck[target.keyPath] = checkTime;
          } else {
            // Key exists (either initially or just created): switch to normal mode.
            _lastMissingCheck.remove(target.keyPath);
            if (wasMissing || previousHash != hash) {
              await onKeyChanged?.call(entry.key, target.keyPath, file);
            }
          }
        } catch (_) {
          // Treat transient read errors as missing and retry in 1 minute.
          _keyExists[target.keyPath] = false;
          _lastMissingCheck[target.keyPath] = checkTime;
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
    _keyExists.clear();
    _lastMissingCheck.clear();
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

  /// Extracts sorted unique value names from parsed registry entries.
  static List<String> extractValueNames(
    Map<String, Map<String, Map<String, String>>> entries,
  ) {
    final names = <String>{};
    for (final subkey in entries.values) {
      names.addAll(subkey.keys);
    }
    final sorted = names.toList()..sort();
    return sorted;
  }

  /// Queries existing value names under [keyPath] using `reg query <key> /s`.
  ///
  /// Returns an empty list if the key does not exist yet or outside Windows.
  static Future<List<String>> listValueNames(String keyPath) async {
    if (!isSupported) return const [];
    final normalized = normalizeKeyPath(keyPath);
    final res = await Process.run('reg', ['query', normalized, '/s']);
    if (res.exitCode != 0) return const [];
    return extractValueNames(parseRegQueryOutput(res.stdout.toString()));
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

  /// Reads the `exists` flag from a `.reg.json` file (defaults to `true`).
  static Future<bool> readExistsFromFile(String filePath) async {
    try {
      final file = File(filePath);
      if (!await file.exists()) return false;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map<String, dynamic> && decoded['exists'] is bool) {
        return decoded['exists'] as bool;
      }
    } catch (_) {
      return false;
    }
    return true;
  }

  /// Filters parsed registry entries by optional value-name glob patterns.
  ///
  /// Example:
  /// - `includeValues: ['Option_*', 'Key_*', 'Joy_*']`
  /// - `excludeValues: ['Window_TopX', 'Window_TopY', 'Window_SizeX', 'Window_SizeY']`
  static Map<String, Map<String, Map<String, String>>> filterRegistryEntries(
    Map<String, Map<String, Map<String, String>>> entries, {
    List<String> includeValues = const [],
    List<String> excludeValues = const [],
  }) {
    final cleanInc = includeValues
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final cleanExc = excludeValues
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (cleanInc.isEmpty && cleanExc.isEmpty) return entries;

    final out = <String, Map<String, Map<String, String>>>{};
    for (final keyEntry in entries.entries) {
      final filteredVals = <String, Map<String, String>>{};
      for (final valEntry in keyEntry.value.entries) {
        final name = valEntry.key;
        if (cleanInc.isNotEmpty &&
            !PatternMatcher.isExcluded(relativePath: name, patterns: cleanInc)) {
          continue;
        }
        if (cleanExc.isNotEmpty &&
            PatternMatcher.isExcluded(relativePath: name, patterns: cleanExc)) {
          continue;
        }
        filteredVals[name] = valEntry.value;
      }
      if (filteredVals.isNotEmpty) {
        out[keyEntry.key] = filteredVals;
      }
    }
    return out;
  }

  /// Writes an empty placeholder `.reg.json` file for a key that does not
  /// exist yet (no error thrown) so it can be tracked and retried every minute.
  static Future<File> writeEmptyStateFile({
    required String keyPath,
    required Directory outputDir,
    List<String> includeValues = const [],
    List<String> excludeValues = const [],
  }) async {
    final normalized = normalizeKeyPath(keyPath);
    final payload = {
      'registryKey': normalized,
      'exists': false,
      if (includeValues.isNotEmpty) 'includeValues': includeValues,
      if (excludeValues.isNotEmpty) 'excludeValues': excludeValues,
      'entries': <String, dynamic>{},
    };
    await outputDir.create(recursive: true);
    final file = File(p.join(outputDir.path, _fileNameForKey(normalized)));
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(payload),
    );
    return file;
  }

  static String _fileNameForKey(String normalized) {
    final shortHash = ObjectStore.computeStringHash(normalized).substring(0, 10);
    final safeName = normalized
        .replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_')
        .replaceAll(RegExp(r'_+'), '_');
    return 'reg_${safeName}_$shortHash.reg.json';
  }

  /// Reads persisted include/exclude value filters from a `.reg.json` file.
  static Future<({List<String> includeValues, List<String> excludeValues})>
      readFiltersFromFile(String filePath) async {
    try {
      final file = File(filePath);
      if (!await file.exists()) {
        return (includeValues: const <String>[], excludeValues: const <String>[]);
      }
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map<String, dynamic>) {
        List<String> list(String key) =>
            ((decoded[key] as List?) ?? const []).map((e) => e.toString()).toList();
        return (
          includeValues: list('includeValues'),
          excludeValues: list('excludeValues'),
        );
      }
    } catch (_) {}
    return (includeValues: const <String>[], excludeValues: const <String>[]);
  }

  /// Exports a Windows registry key to a deterministic `.reg.json` file under
  /// [outputDir] so File Stalker can track it like a normal file.
  ///
  /// If the key does not exist yet on Windows, writes a clean empty-state file
  /// (`exists: false`) instead of throwing an error.
  ///
  /// Throws [UnsupportedError] on non-Windows platforms.
  static Future<File> exportKeyToFile({
    required String keyPath,
    required Directory outputDir,
    List<String> includeValues = const [],
    List<String> excludeValues = const [],
  }) async {
    if (!isSupported) {
      throw UnsupportedError(
        'Windows Registry tracking is only supported on Windows.',
      );
    }

    final normalized = normalizeKeyPath(keyPath);
    final res = await Process.run('reg', ['query', normalized, '/s']);
    if (res.exitCode != 0) {
      return writeEmptyStateFile(
        keyPath: normalized,
        outputDir: outputDir,
        includeValues: includeValues,
        excludeValues: excludeValues,
      );
    }

    final parsed = filterRegistryEntries(
      parseRegQueryOutput(res.stdout.toString()),
      includeValues: includeValues,
      excludeValues: excludeValues,
    );
    final payload = {
      'registryKey': normalized,
      'exists': true,
      if (includeValues.isNotEmpty) 'includeValues': includeValues,
      if (excludeValues.isNotEmpty) 'excludeValues': excludeValues,
      'entries': parsed,
    };

    await outputDir.create(recursive: true);
    final file = File(p.join(outputDir.path, _fileNameForKey(normalized)));
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(payload),
    );
    return file;
  }
}
