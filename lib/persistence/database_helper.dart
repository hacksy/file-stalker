import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Manages SQLite database initialization, schema creation, and FFI setup
/// for Windows desktop and unit/integration tests.
class DatabaseHelper {
  static bool _ffiInitialized = false;

  final String dbPath;
  Database? _database;

  DatabaseHelper({required this.dbPath});

  static void ensureFfiInitialized() {
    if (_ffiInitialized) return;
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      sqfliteFfiInit();
    }
    _ffiInitialized = true;
  }

  Future<Database> get database async {
    if (_database != null && _database!.isOpen) {
      return _database!;
    }
    ensureFfiInitialized();

    if (dbPath != inMemoryDatabasePath) {
      final parentDir = Directory(p.dirname(dbPath));
      if (!await parentDir.exists()) {
        await parentDir.create(recursive: true);
      }
    }

    _database = await databaseFactoryFfi.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 1,
        onConfigure: (db) async {
          await db.execute('PRAGMA foreign_keys = ON');
        },
        onCreate: _onCreate,
      ),
    );
    return _database!;
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE games (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        cover_image_path TEXT,
        provider TEXT NOT NULL,
        provider_id TEXT NOT NULL,
        install_dir TEXT,
        executable_path TEXT,
        platform TEXT NOT NULL,
        repository_status TEXT NOT NULL,
        last_snapshot_at TEXT,
        created_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE repositories (
        id TEXT PRIMARY KEY,
        game_id TEXT NOT NULL UNIQUE,
        game_reference TEXT NOT NULL UNIQUE,
        origin_snapshot_id TEXT NOT NULL,
        current_branch TEXT NOT NULL,
        created_at TEXT NOT NULL,
        FOREIGN KEY (game_id) REFERENCES games(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE tracked_files (
        id TEXT PRIMARY KEY,
        repository_id TEXT NOT NULL,
        original_path TEXT NOT NULL,
        relative_id TEXT NOT NULL,
        file_name TEXT NOT NULL,
        file_size INTEGER NOT NULL,
        sha256_hash TEXT NOT NULL,
        last_modified TEXT NOT NULL,
        status TEXT NOT NULL,
        UNIQUE(repository_id, original_path),
        UNIQUE(repository_id, relative_id),
        FOREIGN KEY (repository_id) REFERENCES repositories(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE snapshots (
        id TEXT PRIMARY KEY,
        repository_id TEXT NOT NULL,
        parent_id TEXT,
        timestamp TEXT NOT NULL,
        branch TEXT NOT NULL,
        author TEXT NOT NULL,
        message TEXT,
        is_origin INTEGER NOT NULL DEFAULT 0,
        FOREIGN KEY (repository_id) REFERENCES repositories(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE INDEX idx_snapshots_repo_branch
      ON snapshots(repository_id, branch, timestamp)
    ''');

    await db.execute('''
      CREATE TABLE snapshot_files (
        snapshot_id TEXT NOT NULL,
        relative_id TEXT NOT NULL,
        original_path TEXT NOT NULL,
        file_name TEXT NOT NULL,
        sha256_hash TEXT NOT NULL,
        file_size INTEGER NOT NULL,
        PRIMARY KEY (snapshot_id, relative_id),
        FOREIGN KEY (snapshot_id) REFERENCES snapshots(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE branches (
        repository_id TEXT NOT NULL,
        name TEXT NOT NULL,
        head_snapshot_id TEXT NOT NULL,
        created_at TEXT NOT NULL,
        PRIMARY KEY (repository_id, name),
        FOREIGN KEY (repository_id) REFERENCES repositories(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE annotations (
        id TEXT PRIMARY KEY,
        snapshot_id TEXT NOT NULL UNIQUE,
        description TEXT NOT NULL,
        author TEXT NOT NULL,
        operation_type TEXT NOT NULL,
        timestamp TEXT NOT NULL,
        provenance TEXT,
        additional_context TEXT,
        FOREIGN KEY (snapshot_id) REFERENCES snapshots(id) ON DELETE CASCADE
      )
    ''');
  }

  Future<void> close() async {
    if (_database != null && _database!.isOpen) {
      await _database!.close();
      _database = null;
    }
  }
}
