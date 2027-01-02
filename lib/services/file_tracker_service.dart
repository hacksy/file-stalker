import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:watcher/watcher.dart';

import '../domain/exceptions/vault_exceptions.dart';
import '../domain/models/annotation.dart';
import '../domain/models/game.dart';
import '../domain/models/tracked_file.dart';
import '../domain/models/tracking_target.dart';
import '../domain/models/trigger_rule.dart';
import '../persistence/game_dao.dart';
import '../persistence/object_store.dart';
import '../persistence/repository_dao.dart';
import 'pattern_matcher.dart';
import 'tracker_service.dart';
import 'version_engine.dart';

export 'tracker_service.dart' show TrackerEvent, TrackerService;

/// Monitors parent directories of tracked files and recursive folders, verifies
/// file stability before reading, compares SHA-256 hashes against the latest
/// snapshot, and triggers debounced automatic snapshots.
class FileTrackerService implements TrackerService {
  @override
  String get trackerId => 'file';
  final GameDao _gameDao;
  final RepositoryDao _repoDao;
  final VersionEngine _versionEngine;

  Duration stabilityDelay;
  Duration autoSnapshotDebounce;
  bool autoSnapshotEnabled;
  String defaultAuthor;

  /// Minimum interval rule (defaults to 10 seconds per requirement #7).
  TriggerRule minIntervalRule;

  /// Repositories for which automatic snapshotting is individually paused.
  final Set<String> pausedRepositoryIds = {};

  @override
  bool isRepositoryPaused(String repositoryId) =>
      pausedRepositoryIds.contains(repositoryId);

  @override
  void setRepositoryPaused(String repositoryId, bool paused) {
    if (paused) {
      pausedRepositoryIds.add(repositoryId);
      _autoSnapshotTimers.remove(repositoryId)?.cancel();
    } else {
      pausedRepositoryIds.remove(repositoryId);
    }
  }

  final Map<String, StreamSubscription<WatchEvent>> _dirSubscriptions = {};
  final Map<String, Set<String>> _watchedDirToRepoIds = {};
  final Map<String, Timer> _checkTimers = {};
  final Map<String, Timer> _autoSnapshotTimers = {};
  final Set<String> _snapshotInFlight = {};
  final Map<String, DateTime> _lastAutoSnapshotAt = {};

  final _eventsController = StreamController<TrackerEvent>.broadcast();
  @override
  Stream<TrackerEvent> get events => _eventsController.stream;

  FileTrackerService({
    required this._gameDao,
    required this._repoDao,
    required this._versionEngine,
    this.stabilityDelay = const Duration(milliseconds: 350),
    this.autoSnapshotDebounce =
        const Duration(seconds: TriggerRule.defaultIntervalSeconds),
    this.autoSnapshotEnabled = true,
    this.defaultAuthor = 'Player',
    TriggerRule? minIntervalRule,
  }) : minIntervalRule = minIntervalRule ?? TriggerRule.defaultMinInterval();

  /// Starts watching parent directories for all repositories that have tracked files.
  @override
  Future<void> startAll() async {
    final repos = await _repoDao.getAllRepositories();
    for (final repo in repos) {
      await syncWatchesForRepository(repo.id);
    }
  }

  /// Synchronizes directory watchers for [repositoryId] with its current
  /// list of tracked files and recursive folder tracking targets.
  @override
  Future<void> syncWatchesForRepository(String repositoryId) async {
    final tracked = await _repoDao.getTrackedFiles(repositoryId);
    final targets = await _repoDao.getTrackingTargets(repositoryId);

    // Remove this repo from all directory mappings first.
    for (final entry in _watchedDirToRepoIds.entries.toList()) {
      entry.value.remove(repositoryId);
      if (entry.value.isEmpty) {
        await _dirSubscriptions.remove(entry.key)?.cancel();
        _watchedDirToRepoIds.remove(entry.key);
      }
    }

    final dirsToWatch = <String>{};
    for (final tf in tracked) {
      dirsToWatch.add(p.normalize(p.dirname(tf.originalPath)));
    }
    for (final target in targets) {
      dirsToWatch.add(
        p.normalize(target.isDirectory ? target.path : p.dirname(target.path)),
      );
    }

    for (final dirPath in dirsToWatch) {
      final normalizedKey = dirPath.toLowerCase();
      final repos =
          _watchedDirToRepoIds.putIfAbsent(normalizedKey, () => <String>{});
      repos.add(repositoryId);

      if (!_dirSubscriptions.containsKey(normalizedKey)) {
        final dir = Directory(dirPath);
        if (await dir.exists()) {
          final watcher = DirectoryWatcher(dir.path);
          final sub = watcher.events.listen(
            (event) => _onDirectoryEvent(normalizedKey, event),
            onError: (Object err) {
              // Handle unavailable drives or deleted directories gracefully.
            },
          );
          _dirSubscriptions[normalizedKey] = sub;
        }
      }
    }
  }

  void _onDirectoryEvent(String normalizedParentDir, WatchEvent event) {
    final repoIds = _watchedDirToRepoIds[normalizedParentDir];
    if (repoIds == null || repoIds.isEmpty) return;

    final eventPath = p.normalize(event.path).toLowerCase();
    for (final repoId in repoIds.toList()) {
      _scheduleTrackedCheck(repoId, changedPath: eventPath);
    }
  }

  void _scheduleTrackedCheck(String repositoryId, {String? changedPath}) {
    _checkTimers[repositoryId]?.cancel();
    _checkTimers[repositoryId] = Timer(stabilityDelay, () async {
      await _processChangeCheck(repositoryId, changedPath: changedPath);
    });
  }

  Future<void> _processChangeCheck(
    String repositoryId, {
    String? changedPath,
  }) async {
    if (_snapshotInFlight.contains(repositoryId)) return;

    final targets = await _repoDao.getTrackingTargets(repositoryId);
    final tracked = await _repoDao.getTrackedFiles(repositoryId);

    if (changedPath != null) {
      final matchesTrackedFile = tracked.any(
        (tf) => p.normalize(tf.originalPath).toLowerCase() == changedPath,
      );
      final matchesNonExcludedTarget = _matchesAnyNonExcludedTarget(
        changedPath: changedPath,
        targets: targets,
      );
      if (!matchesTrackedFile && !matchesNonExcludedTarget) return;
    }

    final hasChanges = await refreshRepository(repositoryId);
    final triggersAutoSnapshot = changedPath == null
        ? targets.isEmpty || targets.any((t) => t.autoSnapshot)
        : shouldTriggerAutoSnapshot(
            changedPath: changedPath,
            targets: targets,
          );
    if (hasChanges &&
        triggersAutoSnapshot &&
        autoSnapshotEnabled &&
        !pausedRepositoryIds.contains(repositoryId)) {
      _scheduleAutoSnapshot(repositoryId);
    }
  }

  /// Determines whether a change to [changedPath] should trigger a new
  /// automatic snapshot given [targets].
  ///
  /// - Exact file target matches take precedence over parent folder targets
  ///   (so a passive `config.ini` inside an auto-snapshotted folder will NOT
  ///   trigger snapshots on its own).
  /// - Files matched only by passive targets (`autoSnapshot == false`) return
  ///   `false` (they remain tracked and are captured whenever another active
  ///   target triggers a snapshot or when a manual snapshot is created).
  static bool shouldTriggerAutoSnapshot({
    required String changedPath,
    required List<TrackingTarget> targets,
  }) {
    final normChanged = p.normalize(changedPath).toLowerCase();

    // 1. Exact file target match (most specific).
    for (final target in targets) {
      if (target.isDirectory) continue;
      final targetNorm = p.normalize(target.path).toLowerCase();
      if (normChanged == targetNorm) {
        if (PatternMatcher.isExcluded(
          relativePath: p.basename(normChanged),
          patterns: target.excludePatterns,
        )) {
          return false;
        }
        return target.autoSnapshot;
      }
    }

    // 2. Parent directory target matches (if any active non-excluded folder
    //    matches, trigger an auto-snapshot).
    var matchedAnyDir = false;
    var excludedByDir = false;
    for (final target in targets) {
      if (!target.isDirectory) continue;
      final targetNorm = p.normalize(target.path).toLowerCase();
      if (!p.isWithin(targetNorm, normChanged)) continue;
      final relPath = p.relative(normChanged, from: targetNorm);
      if (PatternMatcher.isExcluded(
        relativePath: relPath,
        patterns: target.excludePatterns,
      )) {
        excludedByDir = true;
        continue;
      }
      matchedAnyDir = true;
      if (target.autoSnapshot) return true;
    }

    if (excludedByDir && !matchedAnyDir) return false;
    // If no target matched (legacy tracked_file without a TrackingTarget),
    // preserve the original auto-snapshot behavior.
    return !matchedAnyDir;
  }

  bool _matchesAnyNonExcludedTarget({
    required String changedPath,
    required List<TrackingTarget> targets,
  }) {
    for (final target in targets) {
      final targetNorm = p.normalize(target.path).toLowerCase();
      if (target.isDirectory) {
        if (p.isWithin(targetNorm, changedPath)) {
          final relPath = p.relative(changedPath, from: targetNorm);
          if (!PatternMatcher.isExcluded(
            relativePath: relPath,
            patterns: target.excludePatterns,
          )) {
            return true;
          }
        }
      } else if (changedPath == targetNorm) {
        if (!PatternMatcher.isExcluded(
          relativePath: p.basename(changedPath),
          patterns: target.excludePatterns,
        )) {
          return true;
        }
      }
    }
    return false;
  }

  void _scheduleAutoSnapshot(String repositoryId) {
    _autoSnapshotTimers[repositoryId]?.cancel();
    var delay = autoSnapshotDebounce;

    // Enforce trigger rule minimum interval between auto-snapshots.
    final now = DateTime.now().toUtc();
    final last = _lastAutoSnapshotAt[repositoryId];
    if (minIntervalRule.enabled && last != null) {
      final elapsed = now.difference(last);
      final remaining = minIntervalRule.duration - elapsed;
      if (remaining > delay) {
        delay = remaining;
      }
    }

    _autoSnapshotTimers[repositoryId] = Timer(delay, () async {
      await _executeAutoSnapshot(repositoryId);
    });
  }

  Future<void> _executeAutoSnapshot(String repositoryId) async {
    if (_snapshotInFlight.contains(repositoryId)) return;
    if (!autoSnapshotEnabled || pausedRepositoryIds.contains(repositoryId)) {
      return;
    }

    final now = DateTime.now().toUtc();
    final last = _lastAutoSnapshotAt[repositoryId];
    if (!minIntervalRule.allowsSnapshot(lastSnapshotAt: last, now: now)) {
      _scheduleAutoSnapshot(repositoryId);
      return;
    }

    _snapshotInFlight.add(repositoryId);
    try {
      // Recheck right before snapshotting to avoid redundant snapshots.
      final stillHasChanges = await refreshRepository(repositoryId);
      if (!stillHasChanges) return;

      await _versionEngine.createSnapshot(
        repositoryId: repositoryId,
        author: defaultAuthor,
        message: 'Auto-snapshot on file change',
        operationType: OperationType.normalSave,
        annotationDescription: 'Automatic snapshot triggered by file change',
        provenance: 'FileTrackerService',
      );
      _lastAutoSnapshotAt[repositoryId] = DateTime.now().toUtc();
      _eventsController.add(TrackerEvent(
        repositoryId: repositoryId,
        message: 'Automatic snapshot created',
        snapshotCreated: true,
      ));
    } on VaultException catch (e) {
      _eventsController.add(TrackerEvent(
        repositoryId: repositoryId,
        message: 'Auto-snapshot deferred: ${e.message}',
      ));
    } finally {
      _snapshotInFlight.remove(repositoryId);
    }
  }

  /// Manually refreshes all tracked files and recursive directory targets in
  /// [repositoryId]: discovers new files inside tracked folders (respecting
  /// exclusion rules), checks existence, waits for stability, computes SHA-256
  /// hashes, compares against the latest snapshot, and updates DB statuses.
  ///
  /// Returns `true` if the repository has pending changes compared to the
  /// current branch's head snapshot.
  @override
  Future<bool> refreshRepository(String repositoryId) async {
    final repo = await _repoDao.getRepositoryById(repositoryId);
    if (repo == null) return false;

    // Rescan recursive directory targets first so newly added/removed files
    // inside tracked folder trees are reflected immediately.
    final targets = await _repoDao.getTrackingTargets(repo.id);
    if (targets.isNotEmpty) {
      await _versionEngine.rescanTrackingTargets(repo.id);
    }

    final branch = await _repoDao.getBranch(repo.id, repo.currentBranch);
    final headSnap = branch != null
        ? await _repoDao.getSnapshotById(branch.headSnapshotId)
        : null;
    final headByRelId = {
      if (headSnap != null)
        for (final e in headSnap.fileTree) e.relativeId: e,
    };

    final tracked = await _repoDao.getTrackedFiles(repositoryId);
    var anyPending = false;

    for (final tf in tracked) {
      final file = File(tf.originalPath);
      final headEntry = headByRelId[tf.relativeId];

      if (!await file.exists()) {
        if (headEntry != null) anyPending = true;
        await _repoDao.upsertTrackedFile(
          tf.copyWith(status: TrackedFileStatus.missing),
        );
        continue;
      }

      try {
        final stableStat = await _waitForFileStability(file);
        final hash = await ObjectStore.computeFileHash(file);

        TrackedFileStatus newStatus;
        if (headEntry == null) {
          newStatus = TrackedFileStatus.newFile;
          anyPending = true;
        } else if (hash != headEntry.sha256Hash) {
          newStatus = TrackedFileStatus.modified;
          anyPending = true;
        } else {
          newStatus = TrackedFileStatus.clean;
        }

        await _repoDao.upsertTrackedFile(tf.copyWith(
          fileSize: stableStat.size,
          sha256Hash: hash,
          lastModified: stableStat.modified.toUtc(),
          status: newStatus,
        ));
      } on FileLockedException {
        anyPending = true;
        await _repoDao.upsertTrackedFile(
          tf.copyWith(status: TrackedFileStatus.locked),
        );
      } on VaultException {
        anyPending = true;
      }
    }

    final game = await _gameDao.getGameById(repo.gameId);
    if (game != null) {
      await _gameDao.updateGame(game.copyWith(
        repositoryStatus: anyPending
            ? RepositoryStatus.pendingChanges
            : RepositoryStatus.initialized,
      ));
    }

    _eventsController.add(TrackerEvent(repositoryId: repositoryId));
    return anyPending;
  }

  /// Waits briefly until a file's size and modification time stop changing
  /// so we don't read a partially written save file.
  Future<FileStat> _waitForFileStability(File file) async {
    const maxAttempts = 5;
    FileStat prev = await file.stat();
    for (var i = 0; i < maxAttempts; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 60));
      if (!await file.exists()) {
        throw MissingFileException(file.path);
      }
      final next = await file.stat();
      if (next.size == prev.size &&
          next.modified.isAtSameMomentAs(prev.modified)) {
        return next;
      }
      prev = next;
    }
    return prev;
  }

  /// Restores raw [bytes] atomically to [targetPath] on disk.
  @override
  Future<void> restoreBytes(String targetPath, List<int> bytes) async {
    final destFile = File(targetPath);
    await destFile.parent.create(recursive: true);
    final tempFile = File(
      '$targetPath.restore_tmp.${DateTime.now().microsecondsSinceEpoch}',
    );
    try {
      await tempFile.writeAsBytes(bytes, flush: true);
      if (await destFile.exists()) {
        await destFile.delete();
      }
      await tempFile.rename(targetPath);
    } catch (_) {
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
      rethrow;
    }
  }

  @override
  Future<void> dispose() async {
    for (final t in _checkTimers.values) {
      t.cancel();
    }
    for (final t in _autoSnapshotTimers.values) {
      t.cancel();
    }
    _checkTimers.clear();
    _autoSnapshotTimers.clear();
    for (final sub in _dirSubscriptions.values) {
      await sub.cancel();
    }
    _dirSubscriptions.clear();
    _watchedDirToRepoIds.clear();
    await _eventsController.close();
  }
}
