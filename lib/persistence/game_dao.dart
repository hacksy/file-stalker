import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../domain/models/game.dart';
import 'database_helper.dart';

/// Data Access Object for persisting and querying [Game] entries.
class GameDao {
  final DatabaseHelper _dbHelper;

  GameDao(this._dbHelper);

  Future<void> insertGame(Game game) async {
    final db = await _dbHelper.database;
    await db.insert(
      'games',
      game.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> updateGame(Game game) async {
    final db = await _dbHelper.database;
    await db.update(
      'games',
      game.toMap(),
      where: 'id = ?',
      whereArgs: [game.id],
    );
  }

  Future<void> deleteGame(String gameId) async {
    final db = await _dbHelper.database;
    await db.delete(
      'games',
      where: 'id = ?',
      whereArgs: [gameId],
    );
  }

  Future<Game?> getGameById(String id) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'games',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return Game.fromMap(rows.first);
  }

  Future<Game?> getGameByProvider(
    GameProviderType provider,
    String providerId,
  ) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'games',
      where: 'provider = ? AND provider_id = ?',
      whereArgs: [provider.id, providerId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return Game.fromMap(rows.first);
  }

  Future<List<Game>> getAllGames() async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'games',
      orderBy: 'name COLLATE NOCASE ASC',
    );
    return rows.map(Game.fromMap).toList();
  }
}
