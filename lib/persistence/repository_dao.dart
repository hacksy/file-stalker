import 'dart:convert';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../domain/models/annotation.dart';
import '../domain/models/branch.dart';
import '../domain/models/game_pattern.dart';
import '../domain/models/repository.dart';
import '../domain/models/snapshot.dart';
import '../domain/models/tracked_file.dart';
import '../domain/models/tracking_target.dart';
import '../domain/models/trigger_rule.dart';
import 'database_helper.dart';

/// Data Access Object for repositories, tracked files, snapshots,
/// branches, and annotations.
class RepositoryDao {
  final DatabaseHelper _dbHelper;

  RepositoryDao(this._dbHelper);

  // --- Repositories ---

  Future<void> insertRepository(GameRepository repo) async {
    final db = await _dbHelper.database;
    await db.insert('repositories', repo.toMap());
  }

  Future<void> updateRepository(GameRepository repo) async {
    final db = await _dbHelper.database;
    await db.update(
      'repositories',
      repo.toMap(),
      where: 'id = ?',
      whereArgs: [repo.id],
    );
  }

  Future<GameRepository?> getRepositoryById(String id) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'repositories',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return GameRepository.fromMap(rows.first);
  }

  Future<GameRepository?> getRepositoryByGameId(String gameId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'repositories',
      where: 'game_id = ?',
      whereArgs: [gameId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return GameRepository.fromMap(rows.first);
  }

  Future<List<GameRepository>> getAllRepositories() async {
    final db = await _dbHelper.database;
    final rows = await db.query('repositories');
    return rows.map(GameRepository.fromMap).toList();
  }

  // --- Tracked Files ---

  Future<void> upsertTrackedFile(TrackedFile file) async {
    final db = await _dbHelper.database;
    await db.insert(
      'tracked_files',
      file.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteTrackedFile(String fileId) async {
    final db = await _dbHelper.database;
    await db.delete(
      'tracked_files',
      where: 'id = ?',
      whereArgs: [fileId],
    );
  }

  Future<List<TrackedFile>> getTrackedFiles(
    String repositoryId, {
    String? branchName,
  }) async {
    final db = await _dbHelper.database;
    final rows = branchName == null
        ? await db.query(
            'tracked_files',
            where: 'repository_id = ?',
            whereArgs: [repositoryId],
            orderBy: 'file_name COLLATE NOCASE ASC',
          )
        : await db.query(
            'tracked_files',
            where: 'repository_id = ? AND (branch_name = ? OR branch_name IS NULL)',
            whereArgs: [repositoryId, branchName],
            orderBy: 'file_name COLLATE NOCASE ASC',
          );
    return rows.map(TrackedFile.fromMap).toList();
  }

  // --- Snapshots & File Trees ---

  Future<void> insertSnapshot(Snapshot snapshot) async {
    final db = await _dbHelper.database;
    await db.transaction((txn) async {
      await txn.insert('snapshots', snapshot.toMap());
      for (final entry in snapshot.fileTree) {
        await txn.insert('snapshot_files', entry.toMap(snapshot.id));
      }
      if (snapshot.annotation != null) {
        await txn.insert('annotations', snapshot.annotation!.toMap());
      }
    });
  }

  Future<Snapshot?> getSnapshotById(String snapshotId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'snapshots',
      where: 'id = ?',
      whereArgs: [snapshotId],
      limit: 1,
    );
    if (rows.isEmpty) return null;

    final fileTree = await _getSnapshotFiles(db, snapshotId);
    final annotation = await _getAnnotationForSnapshot(db, snapshotId);
    return Snapshot.fromMap(
      rows.first,
      fileTree: fileTree,
      annotation: annotation,
    );
  }

  Future<List<Snapshot>> getSnapshotsForRepository(String repositoryId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'snapshots',
      where: 'repository_id = ?',
      whereArgs: [repositoryId],
      orderBy: 'timestamp ASC',
    );
    if (rows.isEmpty) return const [];

    // Batch-load all snapshot_files and annotations in 2 queries instead of 2*N.
    final fileRows = await db.rawQuery('''
      SELECT sf.*
      FROM snapshot_files sf
      INNER JOIN snapshots s ON s.id = sf.snapshot_id
      WHERE s.repository_id = ?
      ORDER BY sf.relative_id ASC
    ''', [repositoryId]);

    final filesBySnapshot = <String, List<SnapshotFileEntry>>{};
    for (final fr in fileRows) {
      final sid = fr['snapshot_id'] as String;
      filesBySnapshot
          .putIfAbsent(sid, () => [])
          .add(SnapshotFileEntry.fromMap(fr));
    }

    final annRows = await db.rawQuery('''
      SELECT a.*
      FROM annotations a
      INNER JOIN snapshots s ON s.id = a.snapshot_id
      WHERE s.repository_id = ?
    ''', [repositoryId]);

    final annBySnapshot = <String, SnapshotAnnotation>{};
    for (final ar in annRows) {
      final sid = ar['snapshot_id'] as String;
      annBySnapshot[sid] = SnapshotAnnotation.fromMap(ar);
    }

    return [
      for (final row in rows)
        Snapshot.fromMap(
          row,
          fileTree: filesBySnapshot[row['id'] as String] ?? const [],
          annotation: annBySnapshot[row['id'] as String],
        ),
    ];
  }

  Future<List<SnapshotFileEntry>> _getSnapshotFiles(
    Database db,
    String snapshotId,
  ) async {
    final rows = await db.query(
      'snapshot_files',
      where: 'snapshot_id = ?',
      whereArgs: [snapshotId],
      orderBy: 'relative_id ASC',
    );
    return rows.map(SnapshotFileEntry.fromMap).toList();
  }

  Future<SnapshotAnnotation?> _getAnnotationForSnapshot(
    Database db,
    String snapshotId,
  ) async {
    final rows = await db.query(
      'annotations',
      where: 'snapshot_id = ?',
      whereArgs: [snapshotId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return SnapshotAnnotation.fromMap(rows.first);
  }

  Future<void> upsertAnnotation(SnapshotAnnotation annotation) async {
    final db = await _dbHelper.database;
    await db.insert(
      'annotations',
      annotation.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  // --- Branches ---

  Future<void> upsertBranch(Branch branch) async {
    final db = await _dbHelper.database;
    await db.insert(
      'branches',
      branch.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<Branch?> getBranch(String repositoryId, String name) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'branches',
      where: 'repository_id = ? AND name = ?',
      whereArgs: [repositoryId, name],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return Branch.fromMap(rows.first);
  }

  Future<List<Branch>> getBranches(String repositoryId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'branches',
      where: 'repository_id = ?',
      whereArgs: [repositoryId],
      orderBy: 'created_at ASC',
    );
    return rows.map(Branch.fromMap).toList();
  }

  Future<void> deleteBranch(String repositoryId, String name) async {
    final db = await _dbHelper.database;
    await db.delete(
      'branches',
      where: 'repository_id = ? AND name = ?',
      whereArgs: [repositoryId, name],
    );
  }

  Future<void> renameBranch({
    required String repositoryId,
    required String oldName,
    required String newName,
  }) async {
    final db = await _dbHelper.database;
    await db.transaction((txn) async {
      await txn.update(
        'branches',
        {'name': newName},
        where: 'repository_id = ? AND name = ?',
        whereArgs: [repositoryId, oldName],
      );
      await txn.update(
        'repositories',
        {'current_branch': newName},
        where: 'id = ? AND current_branch = ?',
        whereArgs: [repositoryId, oldName],
      );
    });
  }

  // --- Snapshot Editing & Pruning ---

  Future<void> updateSnapshotMessage(String snapshotId, String? message) async {
    final db = await _dbHelper.database;
    await db.update(
      'snapshots',
      {'message': message},
      where: 'id = ?',
      whereArgs: [snapshotId],
    );
  }

  Future<void> updateSnapshotPinned(String snapshotId, bool isPinned) async {
    final db = await _dbHelper.database;
    await db.update(
      'snapshots',
      {'is_pinned': isPinned ? 1 : 0},
      where: 'id = ?',
      whereArgs: [snapshotId],
    );
  }

  Future<void> updateSnapshotTags(String snapshotId, List<String> tags) async {
    final db = await _dbHelper.database;
    await db.update(
      'snapshots',
      {'tags': jsonEncode(tags)},
      where: 'id = ?',
      whereArgs: [snapshotId],
    );
  }

  /// Atomically reparents all children of [snapshotId] to [newParentId],
  /// moves any non-deleted branch heads pointing to [snapshotId] to
  /// [newParentId] (if provided), and deletes [snapshotId] (cascading to
  /// `snapshot_files` and `annotations`).
  ///
  /// Returns the number of child snapshots that were reparented.
  Future<int> deleteSnapshotAndReparent({
    required String repositoryId,
    required String snapshotId,
    required String? newParentId,
  }) async {
    final db = await _dbHelper.database;
    return db.transaction((txn) async {
      final reparented = await txn.update(
        'snapshots',
        {'parent_id': newParentId},
        where: 'repository_id = ? AND parent_id = ?',
        whereArgs: [repositoryId, snapshotId],
      );

      if (newParentId != null) {
        await txn.update(
          'branches',
          {'head_snapshot_id': newParentId},
          where: 'repository_id = ? AND head_snapshot_id = ?',
          whereArgs: [repositoryId, snapshotId],
        );
      }

      await txn.delete(
        'snapshots',
        where: 'repository_id = ? AND id = ?',
        whereArgs: [repositoryId, snapshotId],
      );

      return reparented;
    });
  }

  /// Returns the set of all SHA-256 object hashes still referenced by any
  /// snapshot in [repositoryId].
  Future<Set<String>> getReferencedObjectHashes(String repositoryId) async {
    final db = await _dbHelper.database;
    final rows = await db.rawQuery('''
      SELECT DISTINCT sf.sha256_hash
      FROM snapshot_files sf
      INNER JOIN snapshots s ON s.id = sf.snapshot_id
      WHERE s.repository_id = ?
    ''', [repositoryId]);
    return rows.map((r) => (r['sha256_hash'] as String).toLowerCase()).toSet();
  }

  // --- Tracking Targets (Files, Recursive Folders & Exclusions) ---

  Future<void> upsertTrackingTarget(TrackingTarget target) async {
    final db = await _dbHelper.database;
    await db.insert(
      'tracking_targets',
      target.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteTrackingTarget(String targetId) async {
    final db = await _dbHelper.database;
    await db.delete(
      'tracking_targets',
      where: 'id = ?',
      whereArgs: [targetId],
    );
  }

  Future<TrackingTarget?> getTrackingTargetById(String targetId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'tracking_targets',
      where: 'id = ?',
      whereArgs: [targetId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return TrackingTarget.fromMap(rows.first);
  }

  Future<List<TrackingTarget>> getTrackingTargets(
    String repositoryId, {
    String? branchName,
  }) async {
    final db = await _dbHelper.database;
    final rows = branchName == null
        ? await db.query(
            'tracking_targets',
            where: 'repository_id = ?',
            whereArgs: [repositoryId],
            orderBy: 'created_at ASC',
          )
        : await db.query(
            'tracking_targets',
            where: 'repository_id = ? AND (branch_name = ? OR branch_name IS NULL)',
            whereArgs: [repositoryId, branchName],
            orderBy: 'created_at ASC',
          );
    return rows.map(TrackingTarget.fromMap).toList();
  }

  // --- Trigger Rules ---

  Future<void> upsertTriggerRule(TriggerRule rule) async {
    final db = await _dbHelper.database;
    await db.insert(
      'trigger_rules',
      rule.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteTriggerRule(String ruleId) async {
    final db = await _dbHelper.database;
    await db.delete(
      'trigger_rules',
      where: 'id = ?',
      whereArgs: [ruleId],
    );
  }

  Future<List<TriggerRule>> getTriggerRules({String? repositoryId}) async {
    final db = await _dbHelper.database;
    final rows = repositoryId == null
        ? await db.query('trigger_rules', where: 'repository_id IS NULL')
        : await db.query(
            'trigger_rules',
            where: 'repository_id = ? OR repository_id IS NULL',
            whereArgs: [repositoryId],
          );
    return rows.map(TriggerRule.fromMap).toList();
  }

  // --- Game Pattern Definitions ---

  Future<void> upsertGamePattern(GamePatternDefinition pattern) async {
    final db = await _dbHelper.database;
    await db.insert(
      'game_patterns',
      pattern.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteGamePattern(String patternId) async {
    final db = await _dbHelper.database;
    await db.delete(
      'game_patterns',
      where: 'id = ?',
      whereArgs: [patternId],
    );
  }

  Future<List<GamePatternDefinition>> getAllGamePatterns() async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'game_patterns',
      orderBy: 'game_name COLLATE NOCASE ASC',
    );
    return rows.map(GamePatternDefinition.fromMap).toList();
  }

  /// Ensures built-in seed patterns exist without overwriting user edits.
  Future<void> seedBuiltInGamePatterns() async {
    final db = await _dbHelper.database;
    for (final pattern in GamePatternDefinition.builtInPatterns) {
      await db.insert(
        'game_patterns',
        pattern.toMap(),
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }
  }
}
