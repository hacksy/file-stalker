import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../domain/exceptions/vault_exceptions.dart';
import '../domain/models/annotation.dart';
import '../domain/models/branch.dart';
import '../domain/models/game.dart';
import '../domain/models/repository.dart';
import '../domain/models/retention_policy.dart';
import '../domain/models/snapshot.dart';
import '../domain/models/tracked_file.dart';
import '../domain/models/tracking_target.dart';
import '../persistence/game_dao.dart';
import '../persistence/object_store.dart';
import '../persistence/repository_dao.dart';
import '../persistence/repository_layout.dart';
import 'pattern_matcher.dart';

class BranchSwitchPlan {
  final String fromBranch;
  final String toBranch;
  final bool hasUnsavedChanges;
  final List<FileDiffEntry> fileChanges;

  const BranchSwitchPlan({
    required this.fromBranch,
    required this.toBranch,
    required this.hasUnsavedChanges,
    required this.fileChanges,
  });

  bool get requiresFileChanges =>
      fileChanges.any((e) => e.status != DiffStatus.unchanged);
}

class IntegrityReport {
  final String repositoryId;
  final int totalSnapshots;
  final int totalUniqueObjects;
  final List<String> missingOrCorruptHashes;

  const IntegrityReport({
    required this.repositoryId,
    required this.totalSnapshots,
    required this.totalUniqueObjects,
    required this.missingOrCorruptHashes,
  });

  bool get isValid => missingOrCorruptHashes.isEmpty;
}

/// Core Git-like versioning engine for game files.
///
/// Completely independent of game providers (Steam, manual, emulators)
/// and UI frameworks.
class VersionEngine {
  static const String defaultBranchName = 'main';
  static const _uuid = Uuid();

  final GameDao _gameDao;
  final RepositoryDao _repoDao;
  final RepositoryLayout _layout;

  VersionEngine({
    required this._gameDao,
    required this._repoDao,
    required this._layout,
  });

  /// Initializes a new repository for [game]:
  /// 1. Generates its game reference.
  /// 2. Stores game identification and metadata.
  /// 3. Creates the immutable `vault-origin` object.
  /// 4. Creates the initial branch `main`.
  /// 5. Creates the initial snapshot with `vault-origin` as its parent.
  Future<({GameRepository repository, Snapshot initialSnapshot})>
      initializeRepository({
    required Game game,
    List<String> initialFilePaths = const [],
    String author = 'Player',
  }) async {
    final existing = await _repoDao.getRepositoryByGameId(game.id);
    if (existing != null) {
      throw RepositoryAlreadyExistsException(game.id);
    }

    final now = DateTime.now().toUtc();
    final repoId = _uuid.v4();
    final gameReference = _buildGameReference(game);

    await _layout.initializeRepositoryDirectories(gameReference);
    final objectStore = _layout.objectStoreFor(gameReference);
    await objectStore.ensureInitialized();

    // Create immutable vault-origin object with SHA-256 identifier.
    final originId = ObjectStore.computeStringHash(
      jsonEncode({
        'type': 'vault-origin',
        'repositoryId': repoId,
        'gameReference': gameReference,
        'createdAt': now.toIso8601String(),
      }),
    );

    final originSnapshot = Snapshot(
      id: originId,
      repositoryId: repoId,
      parentId: null,
      timestamp: now,
      branch: defaultBranchName,
      author: 'system',
      message: 'vault-origin',
      isOrigin: true,
      fileTree: const [],
    );

    final repo = GameRepository(
      id: repoId,
      gameId: game.id,
      gameReference: gameReference,
      originSnapshotId: originId,
      currentBranch: defaultBranchName,
      createdAt: now,
    );

    await _repoDao.insertRepository(repo);
    await _repoDao.insertSnapshot(originSnapshot);

    // Create initial `main` branch pointing to origin temporarily until
    // the initial snapshot is created.
    var mainBranch = Branch(
      repositoryId: repoId,
      name: defaultBranchName,
      headSnapshotId: originId,
      createdAt: now,
    );
    await _repoDao.upsertBranch(mainBranch);

    // Register any initial tracked files.
    for (final filePath in initialFilePaths) {
      await _registerTrackedFileInternal(
        repo: repo,
        objectStore: objectStore,
        filePath: filePath,
        existingFiles: await _repoDao.getTrackedFiles(repoId),
      );
    }

    // Create initial snapshot with vault-origin as parent.
    final initialTime = now.add(const Duration(microseconds: 1));
    final trackedFiles = await _repoDao.getTrackedFiles(repoId);
    final treeEntries = <SnapshotFileEntry>[];

    for (final tf in trackedFiles) {
      final file = File(tf.originalPath);
      if (await file.exists()) {
        final stored = await objectStore.storeFile(
          file,
          compress: game.compressBlobs,
        );
        treeEntries.add(SnapshotFileEntry(
          relativeId: tf.relativeId,
          originalPath: tf.originalPath,
          fileName: tf.fileName,
          sha256Hash: stored.hash,
          fileSize: stored.size,
        ));
        await _repoDao.upsertTrackedFile(tf.copyWith(
          sha256Hash: stored.hash,
          fileSize: stored.size,
          status: TrackedFileStatus.clean,
        ));
      }
    }

    final initialSnapshotId = _computeSnapshotId(
      repositoryId: repoId,
      parentId: originId,
      timestamp: initialTime,
      branch: defaultBranchName,
      author: author,
      message: 'Initial snapshot',
      fileTree: treeEntries,
    );

    final initialAnnotation = SnapshotAnnotation(
      id: ObjectStore.computeStringHash('ann:$initialSnapshotId'),
      snapshotId: initialSnapshotId,
      description: 'Initial repository snapshot',
      author: author,
      operationType: OperationType.initial,
      timestamp: initialTime,
      provenance: 'Repository Initialization',
    );

    final initialSnapshot = Snapshot(
      id: initialSnapshotId,
      repositoryId: repoId,
      parentId: originId,
      timestamp: initialTime,
      branch: defaultBranchName,
      author: author,
      message: 'Initial snapshot',
      isOrigin: false,
      fileTree: treeEntries,
      annotation: initialAnnotation,
    );

    await _repoDao.insertSnapshot(initialSnapshot);

    mainBranch = mainBranch.copyWith(headSnapshotId: initialSnapshotId);
    await _repoDao.upsertBranch(mainBranch);

    // Persist on-disk repository manifest & refs.
    await _layout.writeRepositoryManifest(repo, game);
    await _layout.writeBranchRef(gameReference, mainBranch);
    await _layout.writeAnnotationFile(gameReference, initialAnnotation);

    // Update game status.
    await _gameDao.updateGame(game.copyWith(
      repositoryStatus: RepositoryStatus.initialized,
      lastSnapshotAt: initialTime,
    ));

    return (repository: repo, initialSnapshot: initialSnapshot);
  }

  /// Registers a file to be tracked by [repositoryId].
  Future<TrackedFile> addTrackedFile(
    String repositoryId,
    String filePath,
  ) async {
    final repo = await _requireRepository(repositoryId);
    final objectStore = _layout.objectStoreFor(repo.gameReference);
    final existingFiles = await _repoDao.getTrackedFiles(repositoryId);

    final existing = existingFiles
        .where((f) => p.equals(f.originalPath, filePath))
        .firstOrNull;
    if (existing != null) {
      return existing;
    }

    final tracked = await _registerTrackedFileInternal(
      repo: repo,
      objectStore: objectStore,
      filePath: filePath,
      existingFiles: existingFiles,
    );

    await _updateGamePendingStatus(repo);
    return tracked;
  }

  Future<TrackedFile> _registerTrackedFileInternal({
    required GameRepository repo,
    required ObjectStore objectStore,
    required String filePath,
    required List<TrackedFile> existingFiles,
  }) async {
    final file = File(filePath);
    if (!await file.exists()) {
      throw MissingFileException(filePath);
    }

    final stat = await file.stat();
    final hash = await ObjectStore.computeFileHash(file);
    final fileName = p.basename(filePath);
    final relativeId = _generateRelativeId(filePath, existingFiles);

    final tracked = TrackedFile(
      id: _uuid.v4(),
      repositoryId: repo.id,
      originalPath: p.normalize(filePath),
      relativeId: relativeId,
      fileName: fileName,
      fileSize: stat.size,
      sha256Hash: hash,
      lastModified: stat.modified.toUtc(),
      status: TrackedFileStatus.newFile,
    );

    await _repoDao.upsertTrackedFile(tracked);
    return tracked;
  }

  Future<void> removeTrackedFile(String repositoryId, String trackedFileId) async {
    final repo = await _requireRepository(repositoryId);
    await _repoDao.deleteTrackedFile(trackedFileId);
    await _updateGamePendingStatus(repo);
  }

  // --- Tracking Targets (Files, Recursive Folders & Exclusions) ---

  /// Adds a file or recursive directory tracking target with optional
  /// [excludePatterns] and optional [branchName] scoping (when set, this
  /// target is tracked and snapshotted straight to that branch independently).
  Future<TrackingTarget> addTrackingTarget({
    required String repositoryId,
    required String path,
    String? branchName,
    bool? isDirectory,
    bool autoSnapshot = true,
    List<String> excludePatterns = const [],
  }) async {
    final repo = await _requireRepository(repositoryId);
    final normalized = p.normalize(path);
    final detectedDir = isDirectory ?? await Directory(normalized).exists();

    final existing = (await _repoDao.getTrackingTargets(repositoryId))
        .where((t) => p.equals(t.path, normalized))
        .firstOrNull;
    if (existing != null) {
      return updateTrackingTarget(
        repositoryId: repositoryId,
        targetId: existing.id,
        branchName: branchName,
        path: normalized,
        isDirectory: detectedDir,
        autoSnapshot: autoSnapshot,
        excludePatterns: excludePatterns,
      );
    }

    final now = DateTime.now().toUtc();
    final target = TrackingTarget(
      id: _uuid.v4(),
      repositoryId: repo.id,
      branchName: branchName?.trim().isEmpty == true ? null : branchName?.trim(),
      path: normalized,
      isDirectory: detectedDir,
      autoSnapshot: autoSnapshot,
      excludePatterns: excludePatterns
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList(),
      createdAt: now,
      updatedAt: now,
    );

    await _repoDao.upsertTrackingTarget(target);
    await rescanTrackingTargets(repo.id);
    return target;
  }

  /// Updates an existing tracking target's path, branch scope, file/folder mode,
  /// or exclusion rules and gracefully re-indexes `tracked_files` without
  /// modifying existing snapshot history.
  Future<TrackingTarget> updateTrackingTarget({
    required String repositoryId,
    required String targetId,
    String? branchName,
    bool clearBranchName = false,
    String? path,
    bool? isDirectory,
    bool? autoSnapshot,
    List<String>? excludePatterns,
  }) async {
    final repo = await _requireRepository(repositoryId);
    final existing = await _repoDao.getTrackingTargetById(targetId);
    if (existing == null || existing.repositoryId != repo.id) {
      throw VaultException('Tracking target not found: $targetId');
    }

    final nextPath = path != null ? p.normalize(path) : existing.path;
    final nextIsDir = isDirectory ?? existing.isDirectory;
    final nextExcludes = excludePatterns != null
        ? excludePatterns
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList()
        : existing.excludePatterns;

    final updated = existing.copyWith(
      branchName: branchName?.trim().isEmpty == true ? null : branchName?.trim(),
      clearBranchName:
          clearBranchName || (branchName != null && branchName.trim().isEmpty),
      path: nextPath,
      isDirectory: nextIsDir,
      autoSnapshot: autoSnapshot ?? existing.autoSnapshot,
      excludePatterns: nextExcludes,
      updatedAt: DateTime.now().toUtc(),
    );

    await _repoDao.upsertTrackingTarget(updated);
    await rescanTrackingTargets(repo.id, pruneRemovedFromTargets: true);
    return updated;
  }

  Future<void> removeTrackingTarget(
    String repositoryId,
    String targetId, {
    bool pruneTrackedFiles = true,
  }) async {
    final repo = await _requireRepository(repositoryId);
    await _repoDao.deleteTrackingTarget(targetId);
    await rescanTrackingTargets(
      repo.id,
      pruneRemovedFromTargets: pruneTrackedFiles,
    );
  }

  Future<List<TrackingTarget>> listTrackingTargets(String repositoryId) async {
    await _requireRepository(repositoryId);
    return _repoDao.getTrackingTargets(repositoryId);
  }

  /// Scans all configured [TrackingTarget]s recursively, skips paths matched by
  /// each target's exclusion rules, and synchronizes `tracked_files` with the
  /// discovered files.
  ///
  /// When the repository has an active branch with a mapped `targetDir`,
  /// directory targets are resolved relative to that branch's directory when
  /// appropriate. Existing snapshot history is never altered.
  Future<List<TrackedFile>> rescanTrackingTargets(
    String repositoryId, {
    bool pruneRemovedFromTargets = false,
  }) async {
    final repo = await _requireRepository(repositoryId);
    final targets = await _repoDao.getTrackingTargets(repo.id);
    if (targets.isEmpty && !pruneRemovedFromTargets) {
      return _repoDao.getTrackedFiles(repo.id);
    }

    final currentTracked = await _repoDao.getTrackedFiles(repo.id);
    final trackedByPath = {
      for (final tf in currentTracked)
        p.normalize(tf.originalPath).toLowerCase(): tf,
    };

    final activeBranch = await _repoDao.getBranch(repo.id, repo.currentBranch);
    final branchHeadSnap = activeBranch != null
        ? await _repoDao.getSnapshotById(activeBranch.headSnapshotId)
        : null;
    final headByRelId = {
      if (branchHeadSnap != null)
        for (final e in branchHeadSnap.fileTree) e.relativeId: e,
    };

    final discoveredNormalizedPaths = <String>{};
    final allTracked = List<TrackedFile>.from(currentTracked);

    for (final target in targets) {
      // When the active branch maps to a divergent directory (e.g., modded
      // install, alternate save slot, or ROM set), use that root for
      // directory targets.
      final rootPath = (target.isDirectory && activeBranch?.targetDir != null)
          ? activeBranch!.targetDir!
          : target.path;
      if (target.isDirectory) {
        final dir = Directory(rootPath);
        if (!await dir.exists()) continue;

        await for (final entity in dir.list(recursive: true, followLinks: false)) {
          if (entity is! File) continue;
          final absPath = p.normalize(entity.path);
          final relPath = p.relative(absPath, from: rootPath);

          if (PatternMatcher.isExcluded(
            relativePath: relPath,
            patterns: target.excludePatterns,
          )) {
            continue;
          }

          final key = absPath.toLowerCase();
          discoveredNormalizedPaths.add(key);

          final stat = await entity.stat();
          final existing = trackedByPath[key];
          String hash;
          try {
            hash = await ObjectStore.computeFileHash(entity);
          } on VaultException {
            continue;
          }

          if (existing != null) {
            final headEntry = headByRelId[existing.relativeId];
            final newStatus = headEntry == null
                ? TrackedFileStatus.newFile
                : (hash == headEntry.sha256Hash
                    ? TrackedFileStatus.clean
                    : TrackedFileStatus.modified);
            final updated = existing.copyWith(
              branchName: target.branchName,
              clearBranchName: target.branchName == null,
              fileSize: stat.size,
              sha256Hash: hash,
              lastModified: stat.modified.toUtc(),
              status: newStatus,
            );
            await _repoDao.upsertTrackedFile(updated);
            trackedByPath[key] = updated;
          } else {
            final relId = _generateRelativeId(absPath, allTracked);
            final headEntry = headByRelId[relId];
            final newStatus = headEntry == null
                ? TrackedFileStatus.newFile
                : (hash == headEntry.sha256Hash
                    ? TrackedFileStatus.clean
                    : TrackedFileStatus.modified);
            final created = TrackedFile(
              id: _uuid.v4(),
              repositoryId: repo.id,
              branchName: target.branchName,
              originalPath: absPath,
              relativeId: relId,
              fileName: p.basename(absPath),
              fileSize: stat.size,
              sha256Hash: hash,
              lastModified: stat.modified.toUtc(),
              status: newStatus,
            );
            await _repoDao.upsertTrackedFile(created);
            trackedByPath[key] = created;
            allTracked.add(created);
          }
        }
      } else {
        // Single file target
        final absPath = p.normalize(rootPath);
        final fileName = p.basename(absPath);
        if (PatternMatcher.isExcluded(
          relativePath: fileName,
          patterns: target.excludePatterns,
        )) {
          continue;
        }
        final key = absPath.toLowerCase();
        discoveredNormalizedPaths.add(key);

        final file = File(absPath);
        final existing = trackedByPath[key];
        if (!await file.exists()) {
          if (existing != null) {
            await _repoDao.upsertTrackedFile(
              existing.copyWith(status: TrackedFileStatus.missing),
            );
          }
          continue;
        }
        final stat = await file.stat();
        final hash = await ObjectStore.computeFileHash(file);
        if (existing != null) {
          final headEntry = headByRelId[existing.relativeId];
          final newStatus = headEntry == null
              ? TrackedFileStatus.newFile
              : (hash == headEntry.sha256Hash
                  ? TrackedFileStatus.clean
                  : TrackedFileStatus.modified);
          await _repoDao.upsertTrackedFile(existing.copyWith(
            branchName: target.branchName,
            clearBranchName: target.branchName == null,
            fileSize: stat.size,
            sha256Hash: hash,
            lastModified: stat.modified.toUtc(),
            status: newStatus,
          ));
        } else {
          final relId = _generateRelativeId(absPath, allTracked);
          final created = TrackedFile(
            id: _uuid.v4(),
            repositoryId: repo.id,
            branchName: target.branchName,
            originalPath: absPath,
            relativeId: relId,
            fileName: fileName,
            fileSize: stat.size,
            sha256Hash: hash,
            lastModified: stat.modified.toUtc(),
            status: TrackedFileStatus.newFile,
          );
          await _repoDao.upsertTrackedFile(created);
          allTracked.add(created);
        }
      }
    }

    if (pruneRemovedFromTargets) {
      for (final tf in currentTracked) {
        final key = p.normalize(tf.originalPath).toLowerCase();
        if (!discoveredNormalizedPaths.contains(key)) {
          await _repoDao.deleteTrackedFile(tf.id);
        }
      }
    } else {
      // Mark files previously seen under directory targets that disappeared as missing.
      for (final tf in currentTracked) {
        final key = p.normalize(tf.originalPath).toLowerCase();
        if (discoveredNormalizedPaths.contains(key)) continue;
        final belongsToDirTarget = targets.any(
          (t) =>
              t.isDirectory &&
              p.isWithin(t.path, tf.originalPath),
        );
        if (belongsToDirTarget) {
          final stillExists = await File(tf.originalPath).exists();
          if (!stillExists) {
            await _repoDao.upsertTrackedFile(
              tf.copyWith(status: TrackedFileStatus.missing),
            );
          }
        }
      }
    }

    await _updateGamePendingStatus(repo);
    return _repoDao.getTrackedFiles(repo.id);
  }

  /// Creates a new snapshot on [branchName] (or the repository's current
  /// branch if omitted), capturing only the tracked files scoped to that
  /// branch (plus any un-scoped/shared tracked files where `branchName == null`).
  ///
  /// Missing/deleted files are represented as absent from the new snapshot's
  /// file tree.
  Future<Snapshot> createSnapshot({
    required String repositoryId,
    required String author,
    String? branchName,
    String? message,
    OperationType operationType = OperationType.normalSave,
    String? annotationDescription,
    String? provenance,
    Map<String, dynamic>? additionalContext,
  }) async {
    final repo = await _requireRepository(repositoryId);
    final effectiveBranchName = branchName ?? repo.currentBranch;
    final branch = await _repoDao.getBranch(repo.id, effectiveBranchName);
    if (branch == null) {
      throw BranchNotFoundException(effectiveBranchName);
    }

    final objectStore = _layout.objectStoreFor(repo.gameReference);
    final trackedFiles = await _repoDao.getTrackedFiles(
      repo.id,
      branchName: effectiveBranchName,
    );
    final now = DateTime.now().toUtc();

    final game = await _gameDao.getGameById(repo.gameId);
    final compress = game?.compressBlobs ?? true;
    final treeEntries = <SnapshotFileEntry>[];
    for (final tf in trackedFiles) {
      final file = File(tf.originalPath);
      if (!await file.exists()) {
        // Deleted files are absent from subsequent snapshots.
        await _repoDao.upsertTrackedFile(
          tf.copyWith(status: TrackedFileStatus.missing),
        );
        continue;
      }

      final stat = await file.stat();
      final stored = await objectStore.storeFile(file, compress: compress);

      treeEntries.add(SnapshotFileEntry(
        relativeId: tf.relativeId,
        originalPath: tf.originalPath,
        fileName: tf.fileName,
        sha256Hash: stored.hash,
        fileSize: stored.size,
      ));

      await _repoDao.upsertTrackedFile(
        tf.copyWith(
          sha256Hash: stored.hash,
          fileSize: stored.size,
          lastModified: stat.modified.toUtc(),
          status: TrackedFileStatus.clean,
        ),
      );
    }

    final snapshotId = _computeSnapshotId(
      repositoryId: repo.id,
      parentId: branch.headSnapshotId,
      timestamp: now,
      branch: branch.name,
      author: author,
      message: message,
      fileTree: treeEntries,
    );

    SnapshotAnnotation? annotation;
    if (annotationDescription != null || operationType != OperationType.normalSave) {
      annotation = SnapshotAnnotation(
        id: ObjectStore.computeStringHash('ann:$snapshotId'),
        snapshotId: snapshotId,
        description: annotationDescription ?? message ?? operationType.displayName,
        author: author,
        operationType: operationType,
        timestamp: now,
        provenance: provenance,
        additionalContext: additionalContext,
      );
    }

    final snapshot = Snapshot(
      id: snapshotId,
      repositoryId: repo.id,
      parentId: branch.headSnapshotId,
      timestamp: now,
      branch: branch.name,
      author: author,
      message: message,
      isOrigin: false,
      fileTree: treeEntries,
      annotation: annotation,
    );

    await _repoDao.insertSnapshot(snapshot);

    final updatedBranch = branch.copyWith(headSnapshotId: snapshotId);
    await _repoDao.upsertBranch(updatedBranch);
    await _layout.writeBranchRef(repo.gameReference, updatedBranch);

    if (annotation != null) {
      await _layout.writeAnnotationFile(repo.gameReference, annotation);
    }

    if (game != null) {
      await _gameDao.updateGame(game.copyWith(
        repositoryStatus: RepositoryStatus.initialized,
        lastSnapshotAt: now,
      ));
    }

    return snapshot;
  }

  /// Creates a new branch pointing to [fromSnapshotId] (or the current
  /// branch's head if omitted). Optionally maps the branch to a divergent
  /// local directory via [targetDir] (e.g., separate installs, mod packs,
  /// save slots, or ROM sets).
  Future<Branch> createBranch({
    required String repositoryId,
    required String branchName,
    String? fromSnapshotId,
    String? targetDir,
    String? description,
  }) async {
    final trimmed = branchName.trim();
    if (trimmed.isEmpty) {
      throw const VaultException('Branch name cannot be empty.');
    }

    final repo = await _requireRepository(repositoryId);
    final existing = await _repoDao.getBranch(repo.id, trimmed);
    if (existing != null) {
      throw BranchAlreadyExistsException(trimmed);
    }

    String targetSnapshotId;
    if (fromSnapshotId != null) {
      final snap = await _repoDao.getSnapshotById(fromSnapshotId);
      if (snap == null || snap.repositoryId != repo.id) {
        throw SnapshotNotFoundException(fromSnapshotId);
      }
      targetSnapshotId = snap.id;
    } else {
      final currentBranch = await _repoDao.getBranch(repo.id, repo.currentBranch);
      if (currentBranch == null) {
        throw BranchNotFoundException(repo.currentBranch);
      }
      targetSnapshotId = currentBranch.headSnapshotId;
    }

    final branch = Branch(
      repositoryId: repo.id,
      name: trimmed,
      headSnapshotId: targetSnapshotId,
      targetDir: targetDir?.trim().isEmpty == true
          ? null
          : (targetDir != null ? p.normalize(targetDir.trim()) : null),
      description: description?.trim().isEmpty == true
          ? null
          : description?.trim(),
      createdAt: DateTime.now().toUtc(),
    );

    await _repoDao.upsertBranch(branch);
    await _layout.writeBranchRef(repo.gameReference, branch);
    return branch;
  }

  /// Updates a branch's optional mapped directory and/or description.
  Future<Branch> updateBranchMetadata({
    required String repositoryId,
    required String branchName,
    String? targetDir,
    bool clearTargetDir = false,
    String? description,
    bool clearDescription = false,
  }) async {
    final repo = await _requireRepository(repositoryId);
    final existing = await _repoDao.getBranch(repo.id, branchName);
    if (existing == null) {
      throw BranchNotFoundException(branchName);
    }
    final updated = existing.copyWith(
      targetDir: targetDir?.trim().isEmpty == true
          ? null
          : (targetDir != null ? p.normalize(targetDir.trim()) : null),
      clearTargetDir: clearTargetDir || (targetDir != null && targetDir.trim().isEmpty),
      description: description?.trim().isEmpty == true
          ? null
          : description?.trim(),
      clearDescription:
          clearDescription || (description != null && description.trim().isEmpty),
    );
    await _repoDao.upsertBranch(updated);
    await _layout.writeBranchRef(repo.gameReference, updated);
    return updated;
  }

  /// Renames an existing branch, updating `repositories.current_branch` if it
  /// is currently active and syncing on-disk refs.
  Future<Branch> renameBranch({
    required String repositoryId,
    required String oldName,
    required String newName,
  }) async {
    final trimmedNew = newName.trim();
    if (trimmedNew.isEmpty) {
      throw const VaultException('New branch name cannot be empty.');
    }
    final repo = await _requireRepository(repositoryId);
    final existing = await _repoDao.getBranch(repo.id, oldName);
    if (existing == null) {
      throw BranchNotFoundException(oldName);
    }
    if (oldName == trimmedNew) return existing;

    final clash = await _repoDao.getBranch(repo.id, trimmedNew);
    if (clash != null) {
      throw BranchAlreadyExistsException(trimmedNew);
    }

    await _repoDao.renameBranch(
      repositoryId: repo.id,
      oldName: oldName,
      newName: trimmedNew,
    );

    final renamed = (await _repoDao.getBranch(repo.id, trimmedNew))!;
    await _layout.writeBranchRef(repo.gameReference, renamed);

    if (repo.currentBranch == oldName) {
      final updatedRepo = repo.copyWith(currentBranch: trimmedNew);
      final game = await _gameDao.getGameById(repo.gameId);
      if (game != null) {
        await _layout.writeRepositoryManifest(updatedRepo, game);
      }
    }

    return renamed;
  }

  Future<List<Branch>> listBranches(String repositoryId) async {
    await _requireRepository(repositoryId);
    return _repoDao.getBranches(repositoryId);
  }

  /// Inspects what would change if the user switches to [targetBranchName].
  Future<BranchSwitchPlan> previewBranchSwitch(
    String repositoryId,
    String targetBranchName,
  ) async {
    final repo = await _requireRepository(repositoryId);
    final currentBranch = await _repoDao.getBranch(repo.id, repo.currentBranch);
    final targetBranch = await _repoDao.getBranch(repo.id, targetBranchName);
    if (currentBranch == null) {
      throw BranchNotFoundException(repo.currentBranch);
    }
    if (targetBranch == null) {
      throw BranchNotFoundException(targetBranchName);
    }

    final currentSnap =
        await _repoDao.getSnapshotById(currentBranch.headSnapshotId);
    final targetSnap =
        await _repoDao.getSnapshotById(targetBranch.headSnapshotId);
    if (currentSnap == null || targetSnap == null) {
      throw const VaultException('Branch head snapshot missing');
    }

    final hasUnsaved = await hasPendingChanges(repositoryId);
    final diff = diffSnapshots(currentSnap, targetSnap);

    return BranchSwitchPlan(
      fromBranch: repo.currentBranch,
      toBranch: targetBranchName,
      hasUnsavedChanges: hasUnsaved,
      fileChanges: diff.entries,
    );
  }

  /// Switches the repository's active branch to [targetBranchName].
  ///
  /// Never silently overwrites user files: if there are unsaved changes or
  /// tracked files would be modified/removed and [confirmOverwrite] is false,
  /// throws [DirtyWorkingStateException].
  Future<GameRepository> switchBranch({
    required String repositoryId,
    required String targetBranchName,
    bool confirmOverwrite = false,
  }) async {
    final repo = await _requireRepository(repositoryId);
    if (repo.currentBranch == targetBranchName) {
      return repo;
    }

    final plan = await previewBranchSwitch(repositoryId, targetBranchName);
    if (!confirmOverwrite &&
        (plan.hasUnsavedChanges || plan.requiresFileChanges)) {
      throw const DirtyWorkingStateException(
        'Switching branches will modify tracked files on disk. Confirm before proceeding.',
      );
    }

    final targetBranch = await _repoDao.getBranch(repo.id, targetBranchName);
    if (targetBranch == null) {
      throw BranchNotFoundException(targetBranchName);
    }

    final targetSnap =
        await _repoDao.getSnapshotById(targetBranch.headSnapshotId);
    if (targetSnap == null) {
      throw SnapshotNotFoundException(targetBranch.headSnapshotId);
    }

    if (plan.requiresFileChanges || plan.hasUnsavedChanges) {
      final objectStore = _layout.objectStoreFor(repo.gameReference);
      await _applySnapshotTreeToDisk(repo, targetSnap, objectStore);
    }

    final updatedRepo = repo.copyWith(currentBranch: targetBranchName);
    await _repoDao.updateRepository(updatedRepo);

    // If the target branch maps to a divergent directory, re-index tracking
    // targets against that branch's root directory cleanly.
    if (targetBranch.targetDir != null) {
      await rescanTrackingTargets(repo.id, pruneRemovedFromTargets: true);
    }

    final game = await _gameDao.getGameById(repo.gameId);
    if (game != null) {
      await _layout.writeRepositoryManifest(updatedRepo, game);
      await _updateGamePendingStatus(updatedRepo);
    }

    return updatedRepo;
  }

  /// Returns the linear history of [branchName] from its head back to `vault-origin`.
  Future<List<Snapshot>> getBranchHistory(
    String repositoryId,
    String branchName,
  ) async {
    final branch = await _repoDao.getBranch(repositoryId, branchName);
    if (branch == null) {
      throw BranchNotFoundException(branchName);
    }

    final all = await _repoDao.getSnapshotsForRepository(repositoryId);
    final byId = {for (final s in all) s.id: s};

    final chain = <Snapshot>[];
    String? cursor = branch.headSnapshotId;
    final visited = <String>{};
    while (cursor != null && !visited.contains(cursor)) {
      visited.add(cursor);
      final snap = byId[cursor];
      if (snap == null) break;
      chain.add(snap);
      cursor = snap.parentId;
    }
    return chain;
  }

  Future<List<Snapshot>> getAllSnapshots(String repositoryId) async {
    await _requireRepository(repositoryId);
    return _repoDao.getSnapshotsForRepository(repositoryId);
  }

  Future<Snapshot?> getSnapshot(String snapshotId) {
    return _repoDao.getSnapshotById(snapshotId);
  }

  /// Updates an existing snapshot's annotation (description, operation type,
  /// provenance) and optionally its [message], persisting to both SQLite and
  /// `metadata/annotations/<id>.json`.
  Future<Snapshot> updateSnapshotAnnotation({
    required String repositoryId,
    required String snapshotId,
    required String description,
    String? message,
    OperationType? operationType,
    String? author,
    String? provenance,
  }) async {
    final repo = await _requireRepository(repositoryId);
    final snap = await _repoDao.getSnapshotById(snapshotId);
    if (snap == null || snap.repositoryId != repo.id) {
      throw SnapshotNotFoundException(snapshotId);
    }

    if (message != null) {
      final trimmedMsg = message.trim();
      await _repoDao.updateSnapshotMessage(
        snapshotId,
        trimmedMsg.isEmpty ? null : trimmedMsg,
      );
    }

    final existingAnn = snap.annotation;
    final updatedAnn = existingAnn != null
        ? existingAnn.copyWith(
            description: description.trim(),
            operationType: operationType ?? existingAnn.operationType,
            author: author ?? existingAnn.author,
            provenance: provenance ?? existingAnn.provenance,
            timestamp: DateTime.now().toUtc(),
          )
        : SnapshotAnnotation(
            id: ObjectStore.computeStringHash('ann:$snapshotId'),
            snapshotId: snapshotId,
            description: description.trim(),
            author: author ?? snap.author,
            operationType: operationType ?? OperationType.normalSave,
            timestamp: DateTime.now().toUtc(),
            provenance: provenance ?? 'User Annotation Edit',
          );

    await _repoDao.upsertAnnotation(updatedAnn);
    await _layout.writeAnnotationFile(repo.gameReference, updatedAnn);

    return (await _repoDao.getSnapshotById(snapshotId))!;
  }

  /// Safely deletes an intermediate snapshot and reparents its children to
  /// its parent.
  ///
  /// Guardrails:
  /// - Refuses to delete `vault-origin`.
  /// - Refuses to delete a branch HEAD unless [allowDeleteBranchHead] is true
  ///   (when true, moves the branch HEAD to `target.parentId`).
  /// - Optionally removes unreferenced SHA-256 blobs from `objects/` when
  ///   [gcUnreferencedObjects] is true.
  Future<({int reparentedChildren, int deletedObjects})> deleteSnapshot({
    required String repositoryId,
    required String snapshotId,
    bool allowDeleteBranchHead = false,
    bool gcUnreferencedObjects = false,
  }) async {
    final repo = await _requireRepository(repositoryId);
    final target = await _repoDao.getSnapshotById(snapshotId);
    if (target == null || target.repositoryId != repo.id) {
      throw SnapshotNotFoundException(snapshotId);
    }
    if (target.isOrigin) {
      throw const VaultException('Cannot delete the vault-origin snapshot.');
    }
    if (target.isPinned) {
      throw const VaultException(
        'Snapshot is pinned/locked. Unpin it before deleting.',
      );
    }

    final branches = await _repoDao.getBranches(repo.id);
    final headBranches =
        branches.where((b) => b.headSnapshotId == snapshotId).toList();
    if (headBranches.isNotEmpty && !allowDeleteBranchHead) {
      final names = headBranches.map((b) => b.name).join(', ');
      throw VaultException(
        'Cannot delete branch HEAD snapshot ($names) without confirming.',
      );
    }

    final reparented = await _repoDao.deleteSnapshotAndReparent(
      repositoryId: repo.id,
      snapshotId: snapshotId,
      newParentId: target.parentId,
    );

    if (target.annotation != null) {
      await _layout.deleteAnnotationFile(
        repo.gameReference,
        target.annotation!.id,
      );
    }

    // Keep on-disk branch refs in sync if any branch head moved.
    if (target.parentId != null) {
      for (final b in headBranches) {
        final updatedBranch = b.copyWith(headSnapshotId: target.parentId);
        await _layout.writeBranchRef(repo.gameReference, updatedBranch);
      }
    }

    var deletedObjects = 0;
    if (gcUnreferencedObjects) {
      deletedObjects = await collectGarbage(repo.id);
    }

    return (reparentedChildren: reparented, deletedObjects: deletedObjects);
  }

  /// Pins or unpins a snapshot so bulk/auto-pruning never deletes it.
  Future<Snapshot> setSnapshotPinned({
    required String repositoryId,
    required String snapshotId,
    required bool isPinned,
  }) async {
    final repo = await _requireRepository(repositoryId);
    final snap = await _repoDao.getSnapshotById(snapshotId);
    if (snap == null || snap.repositoryId != repo.id) {
      throw SnapshotNotFoundException(snapshotId);
    }
    await _repoDao.updateSnapshotPinned(snapshotId, isPinned);
    return (await _repoDao.getSnapshotById(snapshotId))!;
  }

  /// Replaces the tags list on a snapshot (normalized, trimmed, deduplicated).
  Future<Snapshot> setSnapshotTags({
    required String repositoryId,
    required String snapshotId,
    required List<String> tags,
  }) async {
    final repo = await _requireRepository(repositoryId);
    final snap = await _repoDao.getSnapshotById(snapshotId);
    if (snap == null || snap.repositoryId != repo.id) {
      throw SnapshotNotFoundException(snapshotId);
    }
    final clean = tags
        .map((t) => t.trim().toLowerCase())
        .where((t) => t.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    await _repoDao.updateSnapshotTags(snapshotId, clean);
    return (await _repoDao.getSnapshotById(snapshotId))!;
  }

  /// Evaluates [policy] and deletes only eligible automatic snapshots,
  /// always preserving origin, branch HEADs, pinned snapshots, and manual
  /// snapshots. Returns the number of pruned snapshots and removed blobs.
  Future<({int prunedSnapshots, int deletedObjects})> applyRetentionPolicy({
    required String repositoryId,
    required RetentionPolicy policy,
    DateTime? now,
  }) async {
    if (!policy.enabled) {
      return (prunedSnapshots: 0, deletedObjects: 0);
    }
    final repo = await _requireRepository(repositoryId);
    final refNow = (now ?? DateTime.now()).toUtc();
    final snapshots = await _repoDao.getSnapshotsForRepository(repo.id);
    final branches = await _repoDao.getBranches(repo.id);
    final headIds = branches.map((b) => b.headSnapshotId).toSet();

    // Only automatic snapshots that are not origin, not pinned, not HEAD
    final autoSnaps = snapshots
        .where((s) =>
            !s.isOrigin &&
            !s.isPinned &&
            !headIds.contains(s.id) &&
            (s.message?.startsWith('Auto-snapshot') ?? false))
        .toList()
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp)); // newest first

    final keepIds = <String>{};
    final keptDayKeys = <String>{};
    final thinCutoff = refNow.subtract(Duration(days: policy.thinAfterDays));

    for (var i = 0; i < autoSnaps.length; i++) {
      final s = autoSnaps[i];
      if (i < policy.keepLastAutoSnapshots) {
        keepIds.add(s.id);
        continue;
      }
      if (s.timestamp.isBefore(thinCutoff)) {
        final dayKey =
            '${s.branch}_${s.timestamp.year}-${s.timestamp.month}-${s.timestamp.day}';
        if (keptDayKeys.add(dayKey)) {
          keepIds.add(s.id);
        }
      } else {
        keepIds.add(s.id);
      }
    }

    var pruned = 0;
    for (final s in autoSnaps) {
      if (!keepIds.contains(s.id)) {
        await deleteSnapshot(
          repositoryId: repo.id,
          snapshotId: s.id,
          allowDeleteBranchHead: false,
          gcUnreferencedObjects: false,
        );
        pruned++;
      }
    }

    final deletedObjects = pruned > 0 ? await collectGarbage(repo.id) : 0;
    return (prunedSnapshots: pruned, deletedObjects: deletedObjects);
  }

  /// Computes deduplicated vs. logical disk usage statistics for [repositoryId].
  Future<StorageStats> getStorageStats(String repositoryId) async {
    final repo = await _requireRepository(repositoryId);
    final snapshots = await _repoDao.getSnapshotsForRepository(repo.id);
    final objectStore = _layout.objectStoreFor(repo.gameReference);

    var logicalBytes = 0;
    var pinnedCount = 0;
    final uniqueHashes = <String>{};
    for (final s in snapshots) {
      if (s.isPinned) pinnedCount++;
      for (final f in s.fileTree) {
        logicalBytes += f.fileSize;
        uniqueHashes.add(f.sha256Hash.toLowerCase());
      }
    }

    final storedHashes = await objectStore.listObjectHashes();
    var dedupBytes = 0;
    var unreferenced = 0;
    for (final hash in storedHashes) {
      if (!uniqueHashes.contains(hash)) {
        unreferenced++;
      }
      final file = File(objectStore.objectPathForHash(hash));
      if (await file.exists()) {
        dedupBytes += await file.length();
      }
    }

    return StorageStats(
      repositoryId: repo.id,
      totalSnapshots: snapshots.length,
      pinnedSnapshots: pinnedCount,
      totalLogicalBytes: logicalBytes,
      uniqueObjectCount: uniqueHashes.length,
      storedObjectCount: storedHashes.length,
      deduplicatedBytes: dedupBytes,
      unreferencedObjectCount: unreferenced,
    );
  }

  /// Dry-run preview for a directory target showing which files will be
  /// tracked vs. skipped by [excludePatterns].
  Future<({List<String> included, List<String> excluded})> dryRunTrackingRules({
    required String directoryPath,
    required List<String> excludePatterns,
  }) async {
    final dir = Directory(directoryPath);
    if (!await dir.exists()) {
      return (included: const <String>[], excluded: const <String>[]);
    }
    final included = <String>[];
    final excluded = <String>[];
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final rel = p.relative(entity.path, from: directoryPath);
      if (PatternMatcher.isExcluded(relativePath: rel, patterns: excludePatterns)) {
        excluded.add(rel);
      } else {
        included.add(rel);
      }
    }
    included.sort();
    excluded.sort();
    return (included: included, excluded: excluded);
  }

  /// Computes a lightweight text or hex diff summary between two snapshot
  /// file entries using the content-addressed object store.
  Future<String> diffFileContent({
    required String repositoryId,
    required SnapshotFileEntry? before,
    required SnapshotFileEntry? after,
    int maxLines = 40,
  }) async {
    final repo = await _requireRepository(repositoryId);
    final store = _layout.objectStoreFor(repo.gameReference);

    final bBytes = before != null && await store.hasObject(before.sha256Hash)
        ? await store.readObjectBytes(before.sha256Hash)
        : null;
    final aBytes = after != null && await store.hasObject(after.sha256Hash)
        ? await store.readObjectBytes(after.sha256Hash)
        : null;

    if (bBytes == null && aBytes == null) return 'No data available.';

    try {
      final bText = bBytes != null ? utf8.decode(bBytes) : '';
      final aText = aBytes != null ? utf8.decode(aBytes) : '';
      final bLines = const LineSplitter().convert(bText);
      final aLines = const LineSplitter().convert(aText);
      final out = <String>[];
      final maxLen = bLines.length > aLines.length ? bLines.length : aLines.length;
      for (var i = 0; i < maxLen && out.length < maxLines; i++) {
        final bl = i < bLines.length ? bLines[i] : null;
        final al = i < aLines.length ? aLines[i] : null;
        if (bl == al) continue;
        if (bl != null) out.add('- L${i + 1}: $bl');
        if (al != null) out.add('+ L${i + 1}: $al');
      }
      return out.isEmpty ? 'Identical text contents.' : out.join('\n');
    } catch (_) {
      // Binary file: show concise hex preview diff.
      final bLen = bBytes?.length ?? 0;
      final aLen = aBytes?.length ?? 0;
      String hexHead(List<int>? bytes) {
        if (bytes == null || bytes.isEmpty) return '(empty)';
        return bytes
            .take(16)
            .map((b) => b.toRadixString(16).padLeft(2, '0'))
            .join(' ');
      }
      return 'Binary diff ($bLen B -> $aLen B)\n'
          '- before: ${hexHead(bBytes)}\n'
          '+ after:  ${hexHead(aBytes)}';
    }
  }

  /// Migrates an existing repository's uncompressed blobs to `FSZ1` zlib
  /// compression while keeping images/screenshots and archives raw so
  /// thumbnails and previews keep working seamlessly.
  ///
  /// Also flips `game.compressBlobs = true` for future snapshots.
  Future<({int migratedCount, int bytesSaved})> migrateRepositoryCompression(
    String repositoryId,
  ) async {
    final repo = await _requireRepository(repositoryId);
    final snapshots = await _repoDao.getSnapshotsForRepository(repo.id);
    final objectStore = _layout.objectStoreFor(repo.gameReference);

    // Protect all image/screenshot/archive hashes from compression.
    final skipHashes = <String>{};
    for (final s in snapshots) {
      for (final f in s.fileTree) {
        if (!ObjectStore.shouldCompressPath(f.fileName)) {
          skipHashes.add(f.sha256Hash.toLowerCase());
        }
      }
    }

    final result = await objectStore.migrateToCompressed(
      skipHashes: skipHashes,
    );

    final game = await _gameDao.getGameById(repo.gameId);
    if (game != null && !game.compressBlobs) {
      await _gameDao.updateGame(game.copyWith(compressBlobs: true));
    }

    return result;
  }

  /// Removes binary blobs from `objects/` that are no longer referenced by any
  /// snapshot in [repositoryId].
  Future<int> collectGarbage(String repositoryId) async {
    final repo = await _requireRepository(repositoryId);
    final referenced = await _repoDao.getReferencedObjectHashes(repo.id);
    final objectStore = _layout.objectStoreFor(repo.gameReference);
    final stored = await objectStore.listObjectHashes();
    var removed = 0;
    for (final hash in stored) {
      if (!referenced.contains(hash)) {
        if (await objectStore.deleteObject(hash)) {
          removed++;
        }
      }
    }
    return removed;
  }

  /// Computes file-level differences between [base] and [target] snapshots.
  SnapshotDiff diffSnapshots(Snapshot base, Snapshot target) {
    final baseMap = {for (final e in base.fileTree) e.relativeId: e};
    final targetMap = {for (final e in target.fileTree) e.relativeId: e};
    final allKeys = {...baseMap.keys, ...targetMap.keys}.toList()..sort();

    final entries = <FileDiffEntry>[];
    for (final key in allKeys) {
      final b = baseMap[key];
      final t = targetMap[key];

      if (b == null && t != null) {
        entries.add(FileDiffEntry(
          relativeId: key,
          fileName: t.fileName,
          originalPath: t.originalPath,
          status: DiffStatus.added,
          after: t,
        ));
      } else if (b != null && t == null) {
        entries.add(FileDiffEntry(
          relativeId: key,
          fileName: b.fileName,
          originalPath: b.originalPath,
          status: DiffStatus.removed,
          before: b,
        ));
      } else if (b != null && t != null) {
        final status = b.sha256Hash == t.sha256Hash
            ? DiffStatus.unchanged
            : DiffStatus.modified;
        entries.add(FileDiffEntry(
          relativeId: key,
          fileName: t.fileName,
          originalPath: t.originalPath,
          status: status,
          before: b,
          after: t,
        ));
      }
    }

    return SnapshotDiff(base: base, target: target, entries: entries);
  }

  /// Safely restores tracked files to the state of [snapshotId].
  ///
  /// - Never silently overwrites dirty files when [confirmOverwrite] is false.
  /// - Preserves repository history.
  /// - When restoring a **non-HEAD** snapshot and [createBranchIfNotHead] is
  ///   true (or [newBranchName] is provided):
  ///   - Reuses an existing branch if one already points to [snapshotId]
  ///     (preventing duplicate branches when restoring to snapshot 1 again).
  ///   - Otherwise creates the new named branch at [snapshotId] and switches
  ///     to it.
  /// - Creates a normal snapshot on the active branch after restoration.
  Future<Snapshot> restoreSnapshot({
    required String repositoryId,
    required String snapshotId,
    required String author,
    bool confirmOverwrite = false,
    bool createBranchIfNotHead = false,
    String? newBranchName,
  }) async {
    var repo = await _requireRepository(repositoryId);
    final targetSnap = await _repoDao.getSnapshotById(snapshotId);
    if (targetSnap == null || targetSnap.repositoryId != repo.id) {
      throw SnapshotNotFoundException(snapshotId);
    }
    if (targetSnap.isOrigin) {
      throw const VaultException('Cannot restore the vault-origin object.');
    }

    if (!confirmOverwrite && await hasPendingChanges(repositoryId)) {
      throw const DirtyWorkingStateException(
        'Tracked files have uncommitted changes. Confirm before restoring.',
      );
    }

    final shortId = targetSnap.id.substring(0, 8);
    final currentBranch = await _repoDao.getBranch(repo.id, repo.currentBranch);
    final isHead = currentBranch?.headSnapshotId == targetSnap.id;

    if (!isHead && (createBranchIfNotHead || (newBranchName?.trim().isNotEmpty ?? false))) {
      final branches = await _repoDao.getBranches(repo.id);
      final allSnaps = await _repoDao.getSnapshotsForRepository(repo.id);

      // Reuse an existing branch if it already sits on this exact snapshot OR
      // already holds a restore snapshot pointing directly to this snapshot
      // (prevents duplicate branches when going back and forth).
      final existingAtSnap = branches
          .where((b) => b.headSnapshotId == targetSnap.id)
          .firstOrNull;
      final existingRestoreBranchName = existingAtSnap?.name ??
          allSnaps
              .where((s) =>
                  s.annotation?.additionalContext?['restoredFromSnapshotId'] ==
                      targetSnap.id &&
                  branches.any((b) => b.name == s.branch))
              .firstOrNull
              ?.branch;

      String targetBranchName;
      if (existingRestoreBranchName != null) {
        targetBranchName = existingRestoreBranchName;
      } else {
        targetBranchName = (newBranchName?.trim().isNotEmpty ?? false)
            ? newBranchName!.trim()
            : 'restore-$shortId';
        if (branches.any((b) => b.name == targetBranchName)) {
          targetBranchName =
              '$targetBranchName-${DateTime.now().millisecondsSinceEpoch % 1000}';
        }
        await createBranch(
          repositoryId: repo.id,
          branchName: targetBranchName,
          fromSnapshotId: targetSnap.id,
          description: 'Restored from $shortId',
        );
      }

      repo = repo.copyWith(currentBranch: targetBranchName);
      await _repoDao.updateRepository(repo);
    }

    final objectStore = _layout.objectStoreFor(repo.gameReference);
    await _applySnapshotTreeToDisk(repo, targetSnap, objectStore);

    return createSnapshot(
      repositoryId: repositoryId,
      author: author,
      message: 'Restored to snapshot $shortId',
      operationType: OperationType.restoredSave,
      annotationDescription: 'Restored tracked files from snapshot $shortId',
      provenance: 'Restore from ${targetSnap.id}',
      additionalContext: {
        'restoredFromSnapshotId': targetSnap.id,
        'restoredFromBranch': targetSnap.branch,
      },
    );
  }

  Future<void> _applySnapshotTreeToDisk(
    GameRepository repo,
    Snapshot targetSnap,
    ObjectStore objectStore,
  ) async {
    // 1. Verify all objects in targetSnap exist and are uncorrupted first.
    for (final entry in targetSnap.fileTree) {
      final valid = await objectStore.verifyObject(entry.sha256Hash);
      if (!valid) {
        throw CorruptObjectException(
          entry.sha256Hash,
          'Cannot restore ${entry.fileName}: object missing or corrupt',
        );
      }
    }

    // 2. Restore files from object store to their original paths.
    for (final entry in targetSnap.fileTree) {
      await objectStore.restoreObjectToPath(
        entry.sha256Hash,
        entry.originalPath,
      );
    }

    // 3. Synchronize tracked_files table with target snapshot.
    final currentTracked = await _repoDao.getTrackedFiles(repo.id);
    final targetByRelId = {
      for (final e in targetSnap.fileTree) e.relativeId: e,
    };

    for (final tf in currentTracked) {
      final targetEntry = targetByRelId[tf.relativeId];
      if (targetEntry == null) {
        // File did not exist in target snapshot: mark missing if deleted or remove?
        // Delete from disk if it's currently there so state matches snapshot,
        // and mark as missing.
        final f = File(tf.originalPath);
        if (await f.exists()) {
          await f.delete();
        }
        await _repoDao.upsertTrackedFile(
          tf.copyWith(status: TrackedFileStatus.missing),
        );
      } else {
        final restoredFile = File(targetEntry.originalPath);
        final stat = await restoredFile.stat();
        await _repoDao.upsertTrackedFile(
          tf.copyWith(
            sha256Hash: targetEntry.sha256Hash,
            fileSize: targetEntry.fileSize,
            lastModified: stat.modified.toUtc(),
            status: TrackedFileStatus.clean,
          ),
        );
      }
    }

    // Re-register any file that was in targetSnap but was later untracked.
    final trackedRelIds = currentTracked.map((e) => e.relativeId).toSet();
    for (final entry in targetSnap.fileTree) {
      if (!trackedRelIds.contains(entry.relativeId)) {
        final restoredFile = File(entry.originalPath);
        final stat = await restoredFile.stat();
        await _repoDao.upsertTrackedFile(TrackedFile(
          id: _uuid.v4(),
          repositoryId: repo.id,
          originalPath: entry.originalPath,
          relativeId: entry.relativeId,
          fileName: entry.fileName,
          fileSize: entry.fileSize,
          sha256Hash: entry.sha256Hash,
          lastModified: stat.modified.toUtc(),
          status: TrackedFileStatus.clean,
        ));
      }
    }
  }

  /// Checks whether any tracked file differs from the current branch's head snapshot.
  Future<bool> hasPendingChanges(String repositoryId) async {
    final repo = await _requireRepository(repositoryId);
    final branch = await _repoDao.getBranch(repo.id, repo.currentBranch);
    if (branch == null) return false;

    final headSnap = await _repoDao.getSnapshotById(branch.headSnapshotId);
    if (headSnap == null) return false;

    final headByRelId = {
      for (final e in headSnap.fileTree) e.relativeId: e,
    };
    final trackedFiles = await _repoDao.getTrackedFiles(repo.id);

    for (final tf in trackedFiles) {
      final headEntry = headByRelId[tf.relativeId];
      final file = File(tf.originalPath);
      final exists = await file.exists();

      if (headEntry == null && exists) {
        return true; // New file not yet in snapshot.
      }
      if (headEntry != null && !exists) {
        return true; // File was deleted since last snapshot.
      }
      if (headEntry != null && exists) {
        try {
          final currentHash = await ObjectStore.computeFileHash(file);
          if (currentHash != headEntry.sha256Hash) {
            return true;
          }
        } on VaultException {
          // Locked or inaccessible file — treat as pending/attention needed.
          return true;
        }
      }
    }
    return false;
  }

  /// Verifies all binary objects referenced by all snapshots in [repositoryId].
  Future<IntegrityReport> verifyRepositoryIntegrity(String repositoryId) async {
    final repo = await _requireRepository(repositoryId);
    final snapshots = await _repoDao.getSnapshotsForRepository(repo.id);
    final objectStore = _layout.objectStoreFor(repo.gameReference);

    final uniqueHashes = <String>{};
    for (final snap in snapshots) {
      for (final entry in snap.fileTree) {
        uniqueHashes.add(entry.sha256Hash);
      }
    }

    final badHashes = <String>[];
    for (final hash in uniqueHashes) {
      final ok = await objectStore.verifyObject(hash);
      if (!ok) {
        badHashes.add(hash);
      }
    }

    return IntegrityReport(
      repositoryId: repo.id,
      totalSnapshots: snapshots.length,
      totalUniqueObjects: uniqueHashes.length,
      missingOrCorruptHashes: badHashes,
    );
  }

  Future<GameRepository> _requireRepository(String repositoryId) async {
    final repo = await _repoDao.getRepositoryById(repositoryId);
    if (repo == null) {
      throw RepositoryNotFoundException(repositoryId);
    }
    return repo;
  }

  Future<void> _updateGamePendingStatus(GameRepository repo) async {
    final game = await _gameDao.getGameById(repo.gameId);
    if (game == null) return;
    final pending = await hasPendingChanges(repo.id);
    await _gameDao.updateGame(game.copyWith(
      repositoryStatus: pending
          ? RepositoryStatus.pendingChanges
          : RepositoryStatus.initialized,
    ));
  }

  String _buildGameReference(Game game) {
    final slug = game.name
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    final shortHash = ObjectStore.computeStringHash(game.id).substring(0, 8);
    final safeSlug = slug.isEmpty ? 'game' : slug;
    return '${safeSlug}_$shortHash';
  }

  String _generateRelativeId(
    String filePath,
    List<TrackedFile> existingFiles,
  ) {
    final baseName = p.basename(filePath);
    final pathHash = ObjectStore.computeStringHash(p.normalize(filePath).toLowerCase())
        .substring(0, 8);
    var candidate = '${pathHash}_$baseName';
    final existingIds = existingFiles.map((e) => e.relativeId).toSet();
    var counter = 1;
    while (existingIds.contains(candidate)) {
      candidate = '${pathHash}_${counter}_$baseName';
      counter++;
    }
    return candidate;
  }

  String _computeSnapshotId({
    required String repositoryId,
    required String? parentId,
    required DateTime timestamp,
    required String branch,
    required String author,
    required String? message,
    required List<SnapshotFileEntry> fileTree,
  }) {
    final sortedTree = [...fileTree]
      ..sort((a, b) => a.relativeId.compareTo(b.relativeId));

    final payload = jsonEncode({
      'repositoryId': repositoryId,
      'parentId': parentId,
      'timestamp': timestamp.toUtc().toIso8601String(),
      'branch': branch,
      'author': author,
      'message': message,
      'fileTree': sortedTree
          .map((e) => {
                'relativeId': e.relativeId,
                'sha256Hash': e.sha256Hash,
                'fileSize': e.fileSize,
              })
          .toList(),
    });
    return ObjectStore.computeStringHash(payload);
  }
}
