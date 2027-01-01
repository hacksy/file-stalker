import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../domain/models/annotation.dart';
import '../domain/models/branch.dart';
import '../domain/models/repository.dart';
import '../domain/models/snapshot.dart';
import '../domain/models/tracked_file.dart';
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

  Future<List<TrackedFile>> getTrackedFiles(String repositoryId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'tracked_files',
      where: 'repository_id = ?',
      whereArgs: [repositoryId],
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

    final result = <Snapshot>[];
    for (final row in rows) {
      final id = row['id'] as String;
      final fileTree = await _getSnapshotFiles(db, id);
      final annotation = await _getAnnotationForSnapshot(db, id);
      result.add(Snapshot.fromMap(
        row,
        fileTree: fileTree,
        annotation: annotation,
      ));
    }
    return result;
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
}
