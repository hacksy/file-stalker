import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../persistence/object_store.dart';
import 'tracker_service.dart';
import 'windows_registry_tracker.dart';

/// Windows Registry implementation of [TrackerService].
///
/// - Watches only the currently active game's registry keys by default
///   (`onlyWhenActiveGame = true`).
/// - Serializes keys directly into deterministic `Windows Registry Editor
///   Version 5.00` (`.reg`) text so hashing, `FSZ1` compression, and text diffs
///   work identically to files without requiring permanent mirror files.
/// - Restores snapshots directly back into the live Windows Registry via
///   `reg import <temp.reg>`.
class RegeditTrackerService implements TrackerService {
  bool onlyWhenActiveGame;
  Duration pollInterval;

  final Map<String, Set<String>> _keysByRepo = {};
  final Set<String> _pausedRepoIds = {};
  final Map<String, String> _lastHashByKey = {};
  final _eventsController = StreamController<TrackerEvent>.broadcast();

  String? _activeRepositoryId;
  Timer? _timer;

  RegeditTrackerService({
    this.onlyWhenActiveGame = true,
    this.pollInterval = const Duration(seconds: 10),
  });

  static bool get isSupported => Platform.isWindows;

  @override
  String get trackerId => 'regedit';

  @override
  Stream<TrackerEvent> get events => _eventsController.stream;

  @override
  bool isRepositoryPaused(String repositoryId) =>
      _pausedRepoIds.contains(repositoryId);

  @override
  void setRepositoryPaused(String repositoryId, bool paused) {
    if (paused) {
      _pausedRepoIds.add(repositoryId);
    } else {
      _pausedRepoIds.remove(repositoryId);
    }
  }

  void setActiveRepository(String? repositoryId) {
    _activeRepositoryId = repositoryId;
  }

  void registerKey(String repositoryId, String keyPath) {
    final normalized = WindowsRegistryTracker.normalizeKeyPath(keyPath);
    _keysByRepo.putIfAbsent(repositoryId, () => <String>{}).add(normalized);
  }

  void unregisterRepository(String repositoryId) {
    _keysByRepo.remove(repositoryId);
  }

  List<String> get activeWatchedKeys {
    final out = <String>[];
    for (final entry in _keysByRepo.entries) {
      if (_pausedRepoIds.contains(entry.key)) continue;
      if (!WindowsRegistryWatcher.shouldWatchRepository(
        repositoryId: entry.key,
        activeRepositoryId: _activeRepositoryId,
        onlyWhenActiveGame: onlyWhenActiveGame,
      )) {
        continue;
      }
      out.addAll(entry.value);
    }
    out.sort();
    return out;
  }

  /// Expands `HKCU\` / `HKLM\` to full hive names for `.reg` file compatibility.
  static String expandHivePrefix(String keyPath) {
    final upper = keyPath.toUpperCase();
    if (upper.startsWith(r'HKCU\')) {
      return r'HKEY_CURRENT_USER\' + keyPath.substring(5);
    }
    if (upper.startsWith(r'HKLM\')) {
      return r'HKEY_LOCAL_MACHINE\' + keyPath.substring(5);
    }
    return keyPath;
  }

  /// Serializes parsed registry data (from [WindowsRegistryTracker.parseRegQueryOutput])
  /// into a deterministic `Windows Registry Editor Version 5.00` `.reg` file
  /// string suitable for hashing, diffing, and `reg import`.
  static String serializeToRegFile(
    Map<String, Map<String, Map<String, String>>> parsed,
  ) {
    final sb = StringBuffer('Windows Registry Editor Version 5.00\r\n');
    final keys = parsed.keys.toList()..sort();

    for (final key in keys) {
      sb.write('\r\n[${expandHivePrefix(key)}]\r\n');
      final values = parsed[key]!;
      final names = values.keys.toList()..sort();
      for (final name in names) {
        final entry = values[name]!;
        final type = (entry['type'] ?? 'REG_SZ').toUpperCase();
        final data = entry['data'] ?? '';
        final formattedName = name == '(Default)'
            ? '@'
            : '"${name.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';

        if (type == 'REG_DWORD') {
          final cleanHex = data
              .replaceFirst(RegExp(r'^0x', caseSensitive: false), '')
              .padLeft(8, '0');
          sb.write('$formattedName=dword:$cleanHex\r\n');
        } else {
          final escaped = data.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
          sb.write('$formattedName="$escaped"\r\n');
        }
      }
    }
    return sb.toString();
  }

  @override
  Future<void> startAll() async {
    if (!isSupported || _timer != null) return;
    _timer = Timer.periodic(pollInterval, (_) async {
      for (final repoId in _keysByRepo.keys.toList()) {
        await refreshRepository(repoId);
      }
    });
  }

  @override
  Future<void> syncWatchesForRepository(String repositoryId) async {
    // Polling uses `_keysByRepo` + `_activeRepositoryId` directly.
  }

  @override
  Future<bool> refreshRepository(String repositoryId) async {
    if (!isSupported || _pausedRepoIds.contains(repositoryId)) return false;
    if (!WindowsRegistryWatcher.shouldWatchRepository(
      repositoryId: repositoryId,
      activeRepositoryId: _activeRepositoryId,
      onlyWhenActiveGame: onlyWhenActiveGame,
    )) {
      return false;
    }

    final keys = _keysByRepo[repositoryId];
    if (keys == null || keys.isEmpty) return false;

    var changed = false;
    for (final key in keys) {
      try {
        final res = await Process.run('reg', ['query', key, '/s']);
        if (res.exitCode != 0) continue;
        final parsed = WindowsRegistryTracker.parseRegQueryOutput(
          res.stdout.toString(),
        );
        final regText = serializeToRegFile(parsed);
        final hash = ObjectStore.computeStringHash(regText);
        if (_lastHashByKey[key] != hash) {
          _lastHashByKey[key] = hash;
          changed = true;
        }
      } catch (_) {
        // Ignore transient registry read errors.
      }
    }

    if (changed) {
      _eventsController.add(TrackerEvent(
        repositoryId: repositoryId,
        message: 'Registry key change detected',
      ));
    }
    return changed;
  }

  /// Writes captured `.reg` [bytes] back into the live Windows Registry via
  /// `reg import <temp.reg>`, then deletes the temporary file.
  ///
  /// Throws [UnsupportedError] outside Windows.
  @override
  Future<void> restoreBytes(String targetPath, List<int> bytes) async {
    if (!isSupported) {
      throw UnsupportedError(
        'Restoring Windows Registry snapshots is only supported on Windows.',
      );
    }

    final tempFile = File(
      p.join(
        Directory.systemTemp.path,
        'file_stalker_restore_${DateTime.now().microsecondsSinceEpoch}.reg',
      ),
    );
    try {
      await tempFile.writeAsString(utf8.decode(bytes), flush: true);
      final res = await Process.run('reg', ['import', tempFile.path]);
      if (res.exitCode != 0) {
        throw ProcessException(
          'reg',
          ['import', tempFile.path],
          res.stderr.toString().trim(),
          res.exitCode,
        );
      }
    } finally {
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
    }
  }

  @override
  Future<void> dispose() async {
    _timer?.cancel();
    _timer = null;
    _keysByRepo.clear();
    _lastHashByKey.clear();
    await _eventsController.close();
  }
}
