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
    required GameDao gameDao,
    required RepositoryDao repoDao,
    required RepositoryLayout layout,
    required VersionEngine versionEngine,
    required SteamDiscoveryService steamDiscovery,
  })  : _gameDao = gameDao,
        _repoDao = repoDao,
        _layout = layout,
        _versionEngine = versionEngine,
        _steamDiscovery = steamDiscovery;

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

  /// Adds a game manually when discovery is unavailable or for non-Steam games.
  Future<({Game game, GameRepository? repository})> addManualGame({
    required String name,
    String? installDir,
    String? executablePath,
    String? coverImagePath,
    bool initializeRepo = true,
    List<String> initialFilePaths = const [],
    String author = 'Player',
  }) async {
    final id = _uuid.v4();
    final game = Game(
      id: id,
      name: name.trim(),
      coverImagePath: coverImagePath,
      provider: GameProviderType.manual,
      providerId: id,
      installDir: installDir?.trim().isEmpty == true ? null : installDir?.trim(),
      executablePath: executablePath?.trim().isEmpty == true
          ? null
          : executablePath?.trim(),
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
