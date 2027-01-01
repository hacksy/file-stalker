import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../domain/models/game.dart';
import '../domain/models/repository.dart';
import '../persistence/game_dao.dart';
import '../persistence/repository_dao.dart';
import '../persistence/repository_layout.dart';
import 'steam_discovery_service.dart';
import 'version_engine.dart';

/// Manages the user's personal Game Library, independent of how file
/// versioning works.
class GameLibraryService {
  static const _uuid = Uuid();

  final GameDao _gameDao;
  final RepositoryDao _repoDao;
  final RepositoryLayout _layout;
  final VersionEngine _versionEngine;
  final SteamDiscoveryService _steamDiscovery;

  GameLibraryService({
    required this._gameDao,
    required this._repoDao,
    required this._layout,
    required this._versionEngine,
    required this._steamDiscovery,
  });

  Future<List<Game>> listGames() => _gameDao.getAllGames();

  Future<Game?> getGame(String gameId) => _gameDao.getGameById(gameId);

  Future<GameRepository?> getRepositoryForGame(String gameId) =>
      _repoDao.getRepositoryByGameId(gameId);

  /// Adds a discovered Steam game to the library and optionally initializes
  /// its local repository.
  Future<({Game game, GameRepository? repository})> addSteamGame(
    SteamDiscoveredGame discovered, {
    bool initializeRepo = true,
    List<String> initialFilePaths = const [],
    String author = 'Player',
  }) async {
    final existing = await _gameDao.getGameByProvider(
      GameProviderType.steam,
      discovered.appId,
    );
    if (existing != null) {
      final repo = await _repoDao.getRepositoryByGameId(existing.id);
      return (game: existing, repository: repo);
    }

    final coverPath = await _steamDiscovery.cacheArtwork(
      discovered.appId,
      _layout.artworkDir,
    );

    final game = Game(
      id: _uuid.v4(),
      name: discovered.name,
      coverImagePath: coverPath,
      provider: GameProviderType.steam,
      providerId: discovered.appId,
      installDir: discovered.installDir,
      platform: GamePlatform.windows,
      repositoryStatus: RepositoryStatus.none,
      createdAt: DateTime.now().toUtc(),
    );

    await _gameDao.insertGame(game);

    if (initializeRepo) {
      final init = await _versionEngine.initializeRepository(
        game: game,
        initialFilePaths: initialFilePaths,
        author: author,
      );
      final updatedGame = (await _gameDao.getGameById(game.id)) ?? game;
      return (game: updatedGame, repository: init.repository);
    }

    return (game: game, repository: null);
  }

  /// Adds a game manually when discovery is unavailable or for non-Steam games
  /// (GOG, Epic, itch.io, Emulator / ROMs, Standalone PC, arbitrary folders).
  Future<({Game game, GameRepository? repository})> addManualGame({
    required String name,
    GameProviderType provider = GameProviderType.manual,
    GamePlatform? platform,
    String? providerId,
    String? installDir,
    String? executablePath,
    String? coverImagePath,
    bool initializeRepo = true,
    List<String> initialFilePaths = const [],
    List<String> initialFolderPaths = const [],
    List<String> initialExcludePatterns = const [],
    String author = 'Player',
  }) async {
    final id = _uuid.v4();
    final trimmedInstallDir =
        installDir?.trim().isEmpty == true ? null : installDir?.trim();
    final resolvedCover = (coverImagePath != null && coverImagePath.isNotEmpty)
        ? coverImagePath
        : await detectCoverImage(trimmedInstallDir);
    final resolvedPlatform = platform ?? _currentPlatform();

    final game = Game(
      id: id,
      name: name.trim(),
      coverImagePath: resolvedCover,
      provider: provider,
      providerId: providerId?.trim().isNotEmpty == true ? providerId!.trim() : id,
      installDir: trimmedInstallDir,
      executablePath: executablePath?.trim().isEmpty == true
          ? null
          : executablePath?.trim(),
      platform: resolvedPlatform,
      repositoryStatus: RepositoryStatus.none,
      createdAt: DateTime.now().toUtc(),
    );

    await _gameDao.insertGame(game);

    if (initializeRepo) {
      final init = await _versionEngine.initializeRepository(
        game: game,
        initialFilePaths: initialFilePaths,
        author: author,
      );
      for (final folderPath in initialFolderPaths) {
        await _versionEngine.addTrackingTarget(
          repositoryId: init.repository.id,
          path: folderPath,
          isDirectory: true,
          excludePatterns: initialExcludePatterns,
        );
      }
      final updatedGame = (await _gameDao.getGameById(game.id)) ?? game;
      return (game: updatedGame, repository: init.repository);
    }

    return (game: game, repository: null);
  }

  /// Copies a user-selected cover image into `artwork/` and updates the game.
  Future<Game> updateCoverImage(Game game, String sourceImagePath) async {
    final src = File(sourceImagePath);
    if (!await src.exists()) {
      return game;
    }
    await _layout.artworkDir.create(recursive: true);
    final ext = p.extension(sourceImagePath);
    final destPath = p.join(_layout.artworkDir.path, 'cover_${game.id}$ext');
    await src.copy(destPath);
    final updated = game.copyWith(coverImagePath: destPath);
    await _gameDao.updateGame(updated);
    return updated;
  }

  /// Best-effort detection of common cover/thumbnail image files inside [dirPath].
  Future<String?> detectCoverImage(String? dirPath) async {
    if (dirPath == null || dirPath.isEmpty) return null;
    final dir = Directory(dirPath);
    if (!await dir.exists()) return null;

    const candidates = [
      'cover.jpg',
      'cover.jpeg',
      'cover.png',
      'cover.webp',
      'poster.jpg',
      'poster.png',
      'folder.jpg',
      'folder.png',
      'thumbnail.png',
      'thumbnail.jpg',
      'boxart.png',
      'boxart.jpg',
      'icon.png',
    ];
    for (final name in candidates) {
      final f = File(p.join(dirPath, name));
      if (await f.exists()) return f.path;
    }
    return null;
  }

  static GamePlatform _currentPlatform() {
    if (Platform.isWindows) return GamePlatform.windows;
    if (Platform.isMacOS) return GamePlatform.macos;
    if (Platform.isLinux) return GamePlatform.linux;
    if (Platform.isAndroid) return GamePlatform.android;
    return GamePlatform.other;
  }

  /// Replaces the tags list on [game] (normalized lowercase, trimmed, sorted).
  Future<Game> updateGameTags(Game game, List<String> tags) async {
    final clean = tags
        .map((t) => t.trim().toLowerCase())
        .where((t) => t.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    final updated = game.copyWith(tags: clean);
    await _gameDao.updateGame(updated);
    return updated;
  }

  /// Migrates an existing non-Steam/manual game entry to Steam by linking it
  /// to [steamAppId], updating `provider` to `GameProviderType.steam`, setting
  /// `viewerKey` to `steam:<appId>`, and optionally downloading Steam cover art.
  ///
  /// Preserves the game's repository, snapshots, branches, tracking rules,
  /// annotations, and tags completely untouched.
  Future<Game> migrateGameToSteam({
    required Game game,
    required String steamAppId,
    String? installDir,
    bool fetchCover = true,
    bool overwriteCover = false,
  }) async {
    final trimmedAppId = steamAppId.trim();
    if (trimmedAppId.isEmpty) {
      throw ArgumentError('Steam AppID cannot be empty.');
    }

    String? coverPath = game.coverImagePath;
    if (fetchCover && (overwriteCover || coverPath == null || coverPath.isEmpty)) {
      final fetched = await _steamDiscovery.cacheArtwork(
        trimmedAppId,
        _layout.artworkDir,
      );
      if (fetched != null) {
        coverPath = fetched;
      }
    }

    final updated = game.copyWith(
      provider: GameProviderType.steam,
      providerId: trimmedAppId,
      viewerKey: 'steam:$trimmedAppId',
      installDir: (installDir != null && installDir.trim().isNotEmpty)
          ? installDir.trim()
          : game.installDir,
      coverImagePath: coverPath,
    );

    await _gameDao.updateGame(updated);

    final repo = await _repoDao.getRepositoryByGameId(game.id);
    if (repo != null) {
      await _layout.writeRepositoryManifest(repo, updated);
    }

    return updated;
  }

  Future<GameRepository> ensureRepositoryInitialized(
    Game game, {
    String author = 'Player',
  }) async {
    final existing = await _repoDao.getRepositoryByGameId(game.id);
    if (existing != null) return existing;
    final init = await _versionEngine.initializeRepository(
      game: game,
      author: author,
    );
    return init.repository;
  }

  Future<void> deleteGame(String gameId) async {
    await _gameDao.deleteGame(gameId);
  }
}
