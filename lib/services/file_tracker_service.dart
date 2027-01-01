import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:watcher/watcher.dart';

import '../domain/exceptions/vault_exceptions.dart';
import '../domain/models/annotation.dart';
import '../domain/models/game.dart';
import '../domain/models/tracked_file.dart';
import '../persistence/game_dao.dart';
import '../persistence/object_store.dart';
import '../persistence/repository_dao.dart';
import 'version_engine.dart';

class TrackerEvent {
  final String repositoryId;
  final String? message;
  final bool snapshotCreated;

  const TrackerEvent({
    required this.repositoryId,
    this.message,
    this.snapshotCreated = false,
  });
}

/// Monitors parent directories of tracked files on Windows, verifies file
/// stability before reading, compares SHA-256 hashes against the latest
/// snapshot, and triggers debounced automatic snapshots.
class FileTrackerService {
  final GameDao _gameDao;
  final RepositoryDao _repoDao;
  final VersionEngine _versionEngine;

  Duration stabilityDelay;
  Duration autoSnapshotDebounce;
  bool autoSnapshotEnabled;
  String defaultAuthor;

  final Map<String, StreamSubscription<WatchEvent>> _dirSubscriptions = {};
  final Map<String, Set<String>> _watchedDirToRepoIds = {};
  final Map<String, Timer> _checkTimers = {};
  final Map<String, Timer> _autoSnapshotTimers = {};
  final Set<String> _snapshotInFlight = {};

  final _eventsController = StreamController<TrackerEvent>.broadcast();
  Stream<TrackerEvent> get events => _eventsController.stream;

  FileTrackerService({
    required GameDao gameDao,
    required RepositoryDao repoDao,
    required VersionEngine versionEngine,
    this.stabilityDelay = const Duration(milliseconds: 350),
    this.autoSnapshotDebounce = const Duration(seconds: 2),
    this.autoSnapshotEnabled = true,
    this.defaultAuthor = 'Player',
  })  : _gameDao = gameDao,
        _repoDao = repoDao,
        _versionEngine = versionEngine;

  /// Starts watching parent directories for all repositories that have tracked files.
  Future<void> startAll() async {
    final repos = await _repoDao.getAllRepositories();
    for (final repo in repos) {
      await syncWatchesForRepository(repo.id);
    }
  }

  /// Synchronizes directory watchers for [repositoryId] with its current
  /// list of tracked files.
  Future<void> syncWatchesForRepository(String repositoryId) async {
    final tracked = await _repoDao.getTrackedFiles(repositoryId);

    // Remove this repo from all directory mappings first.
    for (final entry in _watchedDirToRepoIds.entries.toList()) {
      entry.value.remove(repositoryId);
      if (entry.value.isEmpty) {
        await _dirSubscriptions.remove(entry.key)?.cancel();
        _watchedDirToRepoIds.remove(entry.key);
      }
    }

    for (final tf in tracked) {
      final parentDir = p.normalize(p.dirname(tf.originalPath)).toLowerCase();
      final repos = _watchedDirToRepoIds.putIfAbsent(parentDir, () => <String>{});
      repos.add(repositoryId);

      if (!_dirSubscriptions.containsKey(parentDir)) {
        final dir = Directory(p.dirname(tf.originalPath));
        if (await dir.exists()) {
          final watcher = DirectoryWatcher(dir.path);
          final sub = watcher.events.listen(
            (event) => _onDirectoryEvent(parentDir, event),
            onError: (Object err) {
              // Handle unavailable drives or deleted directories gracefully.
            },
          );
          _dirSubscriptions[parentDir] = sub;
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

    final tracked = await _repoDao.getTrackedFiles(repositoryId);
    if (changedPath != null) {
      final isTrackedPath = tracked.any(
        (tf) => p.normalize(tf.originalPath).toLowerCase() == changedPath,
      );
      if (!isTrackedPath) return;
    }

    final hasChanges = await refreshRepository(repositoryId);
    if (hasChanges && autoSnapshotEnabled) {
      _scheduleAutoSnapshot(repositoryId);
    }
  }

  void _scheduleAutoSnapshot(String repositoryId) {
    _autoSnapshotTimers[repositoryId]?.cancel();
    _autoSnapshotTimers[repositoryId] = Timer(autoSnapshotDebounce, () async {
      await _executeAutoSnapshot(repositoryId);
    });
  }

  Future<void> _executeAutoSnapshot(String repositoryId) async {
    if (_snapshotInFlight.contains(repositoryId)) return;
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

  /// Manually refreshes all tracked files in [repositoryId]:
  /// checks existence, waits for stability, computes SHA-256 hashes,
  /// compares against the latest snapshot, and updates DB statuses.
  ///
  /// Returns `true` if the repository has pending changes compared to the
  /// current branch's head snapshot.
  Future<bool> refreshRepository(String repositoryId) async {
    final repo = await _repoDao.getRepositoryById(repositoryId);
    if (repo == null) return false;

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
