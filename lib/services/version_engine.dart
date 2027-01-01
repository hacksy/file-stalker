import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../domain/exceptions/vault_exceptions.dart';
import '../domain/models/annotation.dart';
import '../domain/models/branch.dart';
import '../domain/models/game.dart';
import '../domain/models/repository.dart';
import '../domain/models/snapshot.dart';
import '../domain/models/tracked_file.dart';
import '../persistence/game_dao.dart';
import '../persistence/object_store.dart';
import '../persistence/repository_dao.dart';
import '../persistence/repository_layout.dart';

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
    required GameDao gameDao,
    required RepositoryDao repoDao,
    required RepositoryLayout layout,
  })  : _gameDao = gameDao,
        _repoDao = repoDao,
        _layout = layout;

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
        final stored = await objectStore.storeFile(file);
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

  /// Creates a new snapshot on the current branch capturing the current state
  /// of all tracked files.
  ///
  /// Missing/deleted files are represented as absent from the new snapshot's
  /// file tree.
  Future<Snapshot> createSnapshot({
    required String repositoryId,
    required String author,
    String? message,
    OperationType operationType = OperationType.normalSave,
    String? annotationDescription,
    String? provenance,
    Map<String, dynamic>? additionalContext,
  }) async {
    final repo = await _requireRepository(repositoryId);
    final branch = await _repoDao.getBranch(repo.id, repo.currentBranch);
    if (branch == null) {
      throw BranchNotFoundException(repo.currentBranch);
    }

    final objectStore = _layout.objectStoreFor(repo.gameReference);
    final trackedFiles = await _repoDao.getTrackedFiles(repo.id);
    final now = DateTime.now().toUtc();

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
      final stored = await objectStore.storeFile(file);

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

    final game = await _gameDao.getGameById(repo.gameId);
    if (game != null) {
      await _gameDao.updateGame(game.copyWith(
        repositoryStatus: RepositoryStatus.initialized,
        lastSnapshotAt: now,
      ));
    }

    return snapshot;
  }

  /// Creates a new branch pointing to [fromSnapshotId] (or the current
  /// branch's head if omitted).
  Future<Branch> createBranch({
    required String repositoryId,
    required String branchName,
    String? fromSnapshotId,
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
      createdAt: DateTime.now().toUtc(),
    );

    await _repoDao.upsertBranch(branch);
    await _layout.writeBranchRef(repo.gameReference, branch);
    return branch;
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
  /// - Creates a normal snapshot on the current branch after restoration.
  Future<Snapshot> restoreSnapshot({
    required String repositoryId,
    required String snapshotId,
    required String author,
    bool confirmOverwrite = false,
  }) async {
    final repo = await _requireRepository(repositoryId);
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

    final objectStore = _layout.objectStoreFor(repo.gameReference);
    await _applySnapshotTreeToDisk(repo, targetSnap, objectStore);

    final shortId = targetSnap.id.substring(0, 8);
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
