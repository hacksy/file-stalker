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

    final isDesktop =
        Platform.isWindows || Platform.isLinux || Platform.isMacOS;
    final factory = isDesktop ? databaseFactoryFfi : databaseFactory;
    _database = await factory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 8,
        onConfigure: (db) async {
          await db.execute('PRAGMA foreign_keys = ON');
        },
        onCreate: _onCreate,
        onUpgrade: _onUpgrade,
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
        viewer_key TEXT,
        install_dir TEXT,
        executable_path TEXT,
        platform TEXT NOT NULL,
        repository_status TEXT NOT NULL,
        compress_blobs INTEGER NOT NULL DEFAULT 1,
        tags TEXT NOT NULL DEFAULT '[]',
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
        branch_name TEXT,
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
        is_pinned INTEGER NOT NULL DEFAULT 0,
        tags TEXT NOT NULL DEFAULT '[]',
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
        target_dir TEXT,
        description TEXT,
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

    await _createV2Tables(db);
  }

  Future<void> _createV2Tables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS tracking_targets (
        id TEXT PRIMARY KEY,
        repository_id TEXT NOT NULL,
        branch_name TEXT,
        path TEXT NOT NULL,
        is_directory INTEGER NOT NULL DEFAULT 0,
        auto_snapshot INTEGER NOT NULL DEFAULT 1,
        exclude_patterns TEXT NOT NULL DEFAULT '[]',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        UNIQUE(repository_id, path),
        FOREIGN KEY (repository_id) REFERENCES repositories(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS trigger_rules (
        id TEXT PRIMARY KEY,
        repository_id TEXT,
        type TEXT NOT NULL,
        enabled INTEGER NOT NULL DEFAULT 1,
        config TEXT NOT NULL DEFAULT '{}',
        updated_at TEXT NOT NULL,
        FOREIGN KEY (repository_id) REFERENCES repositories(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS game_patterns (
        id TEXT PRIMARY KEY,
        game_name TEXT NOT NULL,
        provider TEXT NOT NULL,
        platform_tags TEXT NOT NULL DEFAULT '[]',
        path_template TEXT NOT NULL,
        is_directory INTEGER NOT NULL DEFAULT 1,
        exclude_patterns TEXT NOT NULL DEFAULT '[]',
        description TEXT,
        is_built_in INTEGER NOT NULL DEFAULT 0
      )
    ''');
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await _tryAddColumn(db, 'branches', 'target_dir', 'TEXT');
      await _tryAddColumn(db, 'branches', 'description', 'TEXT');
      await _createV2Tables(db);
    }
    if (oldVersion < 3) {
      await _tryAddColumn(db, 'games', 'viewer_key', 'TEXT');
    }
    if (oldVersion < 4) {
      await _tryAddColumn(
        db,
        'snapshots',
        'is_pinned',
        'INTEGER NOT NULL DEFAULT 0',
      );
      await _tryAddColumn(
        db,
        'snapshots',
        'tags',
        "TEXT NOT NULL DEFAULT '[]'",
      );
    }
    if (oldVersion < 5) {
      // Preserve legacy games as uncompressed until explicitly migrated;
      // newly created games default to compressBlobs = true.
      await _tryAddColumn(
        db,
        'games',
        'compress_blobs',
        'INTEGER NOT NULL DEFAULT 0',
      );
    }
    if (oldVersion < 6) {
      await _tryAddColumn(
        db,
        'games',
        'tags',
        "TEXT NOT NULL DEFAULT '[]'",
      );
    }
    if (oldVersion < 7) {
      await _tryAddColumn(db, 'tracked_files', 'branch_name', 'TEXT');
      await _tryAddColumn(db, 'tracking_targets', 'branch_name', 'TEXT');
    }
    if (oldVersion < 8) {
      await _tryAddColumn(
        db,
        'tracking_targets',
        'auto_snapshot',
        'INTEGER NOT NULL DEFAULT 1',
      );
    }
  }

  Future<void> _tryAddColumn(
    Database db,
    String table,
    String column,
    String typeDef,
  ) async {
    final cols = await db.rawQuery('PRAGMA table_info($table)');
    final exists = cols.any((c) => c['name'] == column);
    if (!exists) {
      await db.execute('ALTER TABLE $table ADD COLUMN $column $typeDef');
    }
  }

  Future<void> close() async {
    if (_database != null && _database!.isOpen) {
      await _database!.close();
      _database = null;
    }
  }
}
