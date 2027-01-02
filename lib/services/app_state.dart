import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../domain/models/annotation.dart';
import '../domain/models/branch.dart';
import '../domain/models/game.dart';
import '../domain/models/game_pattern.dart';
import '../domain/models/lua_viewer.dart';
import '../domain/models/repository.dart';
import '../domain/models/retention_policy.dart';
import '../domain/models/snapshot.dart';
import '../domain/models/tracked_file.dart';
import '../domain/models/tracking_target.dart';
import '../domain/models/trigger_rule.dart';
import '../persistence/database_helper.dart';
import '../persistence/game_dao.dart';
import '../persistence/repository_dao.dart';
import '../persistence/repository_layout.dart';
import 'background_tray_service.dart';
import 'dart_viewer_registry.dart';
import 'export_service.dart';
import 'file_tracker_service.dart';
import 'game_library_service.dart';
import 'game_profile_database_service.dart';
import 'lua_viewer_service.dart';
import 'pattern_matcher.dart';
import 'previewer_plugin_registry.dart';
import 'save_database_importer_service.dart';
import 'steam_discovery_service.dart';
import 'steam_running_game_service.dart';
import 'version_engine.dart';
import 'web_export_service.dart';
import 'windows_registry_tracker.dart';

/// Coordinates domain services and exposes reactive state to the Flutter UI.
class AppState extends ChangeNotifier {
  late final Directory appDataDir;
  late final RepositoryLayout layout;
  late final DatabaseHelper dbHelper;
  late final GameDao gameDao;
  late final RepositoryDao repoDao;
  late final VersionEngine versionEngine;
  late final SteamDiscoveryService steamDiscovery;
  late final GameLibraryService libraryService;
  late final FileTrackerService fileTracker;
  late final ExportService exportService;
  late final LuaViewerService luaViewerService;
  late final DartViewerRegistry dartViewerRegistry;
  late final PreviewerPluginRegistry previewerPluginRegistry;
  late final WebExportService webExportService;
  late final SaveDatabaseImporterService saveDatabaseImporter;
  late final GameProfileDatabaseService gameProfileDb;
  late final WindowsRegistryWatcher registryWatcher;
  late final SteamRunningGameService steamRunningGameService;

  StreamSubscription<TrackerEvent>? _trackerSub;

  bool isInitialized = false;
  bool isBusy = false;
  String? lastNotification;

  List<Game> games = [];
  Game? selectedGame;
  GameRepository? selectedRepository;
  List<TrackedFile> trackedFiles = [];
  List<TrackingTarget> trackingTargets = [];
  List<Snapshot> snapshots = [];
  List<Branch> branches = [];
  List<GamePatternDefinition> gamePatterns = [];
  TriggerRule minIntervalRule = TriggerRule.defaultMinInterval();
  RetentionPolicy retentionPolicy = const RetentionPolicy(); // OFF by default
  StorageStats? selectedStorageStats;
  int databaseSizeBytes = 0;
  String? lastRestoreSnapshotId;
  bool hasPendingChanges = false;

  String authorName = 'Player';
  bool autoSnapshotEnabled = true;
  int autoSnapshotDebounceSeconds = TriggerRule.defaultIntervalSeconds;
  bool trackRegistryOnlyWhenActiveGame = true; // default ON
  bool followRunningSteamGame = false; // default OFF
  bool runInBackgroundOnClose = true;
  bool minimizeToTray = false;
  BackgroundTrayService? trayService;

  Future<void> initialize({
    Directory? overrideAppDataDir,
    bool enableDesktopTray = false,
  }) async {
    if (isInitialized) return;

    if (overrideAppDataDir != null) {
      appDataDir = overrideAppDataDir;
    } else {
      final supportDir = await getApplicationSupportDirectory();
      appDataDir = Directory(p.join(supportDir.path, 'application-data'));
    }

    layout = RepositoryLayout(appDataDir);
    await layout.ensureRootDirectories();

    dbHelper = DatabaseHelper(dbPath: layout.databasePath);
    gameDao = GameDao(dbHelper);
    repoDao = RepositoryDao(dbHelper);

    versionEngine = VersionEngine(
      gameDao: gameDao,
      repoDao: repoDao,
      layout: layout,
    );
    steamDiscovery = SteamDiscoveryService();
    libraryService = GameLibraryService(
      gameDao: gameDao,
      repoDao: repoDao,
      layout: layout,
      versionEngine: versionEngine,
      steamDiscovery: steamDiscovery,
    );
    fileTracker = FileTrackerService(
      gameDao: gameDao,
      repoDao: repoDao,
      versionEngine: versionEngine,
      autoSnapshotEnabled: autoSnapshotEnabled,
      autoSnapshotDebounce: Duration(seconds: autoSnapshotDebounceSeconds),
      defaultAuthor: authorName,
      minIntervalRule: minIntervalRule,
    );
    exportService = ExportService(layout);
    luaViewerService = LuaViewerService(layout.viewersDir);
    dartViewerRegistry = DartViewerRegistry();
    previewerPluginRegistry = PreviewerPluginRegistry(
      luaService: luaViewerService,
      dartRegistry: dartViewerRegistry,
    );
    webExportService = WebExportService(
      layout: layout,
      pluginRegistry: previewerPluginRegistry,
    );
    saveDatabaseImporter = SaveDatabaseImporterService(
      gameDao: gameDao,
      repoDao: repoDao,
      layout: layout,
      versionEngine: versionEngine,
    );
    gameProfileDb = GameProfileDatabaseService(layout.profilesDir);
    await gameProfileDb.load();
    registryWatcher = WindowsRegistryWatcher(
      onlyWhenActiveGame: trackRegistryOnlyWhenActiveGame,
      onKeyChanged: (repositoryId, keyPath, file) async {
        await fileTracker.refreshRepository(repositoryId);
      },
    );
    steamRunningGameService = SteamRunningGameService(
      enabled: followRunningSteamGame,
      onRunningAppIdChanged: (appId) async {
        if (appId == null) return;
        final match = games
            .where((g) => g.provider == GameProviderType.steam && g.providerId == appId)
            .firstOrNull;
        if (match != null && selectedGame?.id != match.id) {
          await selectGame(match);
        }
      },
    );

    await repoDao.seedBuiltInGamePatterns();
    await _loadGlobalConfig();

    _trackerSub = fileTracker.events.listen((event) async {
      if (event.message != null) {
        lastNotification = event.message;
      }
      await reloadGames();
      if (selectedRepository?.id == event.repositoryId) {
        await _loadSelectedRepositoryDetails();
      }
      notifyListeners();
    });

    await reloadGames();
    if (games.isNotEmpty) {
      await selectGame(games.first);
    }
    await fileTracker.startAll();
    await _restoreRegistryWatches();

    if (enableDesktopTray && BackgroundTrayService.isSupportedPlatform) {
      trayService = BackgroundTrayService(this)
        ..runInBackgroundOnClose = runInBackgroundOnClose
        ..minimizeToTray = minimizeToTray;
      await trayService!.initialize();
    }

    isInitialized = true;
    notifyListeners();
  }

  /// Re-registers persisted Windows Registry keys (`*.reg.json` tracking
  /// targets) into [registryWatcher] on startup so tracking resumes after
  /// restarting the app.
  Future<void> _restoreRegistryWatches() async {
    final repos = await repoDao.getAllRepositories();
    for (final repo in repos) {
      final targets = await repoDao.getTrackingTargets(repo.id);
      for (final target in targets) {
        if (!target.path.toLowerCase().endsWith('.reg.json')) continue;
        final keyPath =
            await WindowsRegistryTracker.readKeyPathFromFile(target.path);
        if (keyPath == null) continue;
        final filters =
            await WindowsRegistryTracker.readFiltersFromFile(target.path);
        registryWatcher.registerKey(
          repositoryId: repo.id,
          keyPath: keyPath,
          outputDir: Directory(p.dirname(target.path)),
          includeValues: filters.includeValues,
          excludeValues: filters.excludeValues,
        );
      }
    }
    registryWatcher.setActiveRepository(selectedRepository?.id);
  }

  Future<void> reloadGames() async {
    games = await libraryService.listGames();
    if (selectedGame != null) {
      final refreshed =
          games.where((g) => g.id == selectedGame!.id).firstOrNull;
      selectedGame = refreshed;
    }
    try {
      final dbFile = File(layout.databasePath);
      databaseSizeBytes = await dbFile.exists() ? await dbFile.length() : 0;
    } catch (_) {
      databaseSizeBytes = 0;
    }
    notifyListeners();
  }

  Future<void> selectGame(Game game) async {
    selectedGame = game;
    selectedRepository = await libraryService.getRepositoryForGame(game.id);
    registryWatcher.setActiveRepository(selectedRepository?.id);
    await _loadSelectedRepositoryDetails();
    notifyListeners();
  }

  Future<void> _loadGlobalConfig() async {
    gamePatterns = await repoDao.getAllGamePatterns();
    final rules = await repoDao.getTriggerRules();
    final storedMinInterval = rules
        .where((r) => r.type == TriggerRuleType.minInterval && r.repositoryId == null)
        .firstOrNull;
    if (storedMinInterval != null) {
      minIntervalRule = storedMinInterval;
      autoSnapshotDebounceSeconds = storedMinInterval.seconds;
      fileTracker.minIntervalRule = storedMinInterval;
      fileTracker.autoSnapshotDebounce = storedMinInterval.duration;
    } else {
      minIntervalRule = TriggerRule.defaultMinInterval(
        seconds: TriggerRule.defaultIntervalSeconds,
      );
      await repoDao.upsertTriggerRule(minIntervalRule);
    }
  }

  Future<void> _loadSelectedRepositoryDetails() async {
    final repo = selectedRepository;
    if (repo == null) {
      trackedFiles = [];
      trackingTargets = [];
      snapshots = [];
      branches = [];
      selectedStorageStats = null;
      hasPendingChanges = false;
      return;
    }

    selectedRepository = await repoDao.getRepositoryById(repo.id) ?? repo;
    trackedFiles = await repoDao.getTrackedFiles(repo.id);
    trackingTargets = await repoDao.getTrackingTargets(repo.id);
    snapshots = await versionEngine.getAllSnapshots(repo.id);
    branches = await versionEngine.listBranches(repo.id);
    selectedStorageStats = await versionEngine.getStorageStats(repo.id);
    hasPendingChanges = await versionEngine.hasPendingChanges(repo.id);
  }

  Future<List<SteamDiscoveredGame>> discoverSteamGames() {
    return steamDiscovery.discoverGames();
  }

  Future<Game> addSteamGame(
    SteamDiscoveredGame discovered, {
    List<String> initialFilePaths = const [],
  }) async {
    isBusy = true;
    notifyListeners();
    try {
      final res = await libraryService.addSteamGame(
        discovered,
        initializeRepo: true,
        initialFilePaths: initialFilePaths,
        author: authorName,
      );
      if (res.repository != null) {
        // Prefill tags, matching local save paths, exclusions, and registry keys
        // from the standalone `profiles/game_profiles.json` database if found.
        final profile = await gameProfileDb.findBySteamAppId(discovered.appId);
        if (profile != null) {
          final prefill = await gameProfileDb.buildPrefill(profile);
          if (prefill.tags.isNotEmpty) {
            await libraryService.updateGameTags(res.game, prefill.tags);
          }
          for (final savePath in prefill.existingPaths) {
            await versionEngine.addTrackingTarget(
              repositoryId: res.repository!.id,
              path: savePath,
              isDirectory: prefill.isDirectory,
              excludePatterns: prefill.excludePatterns,
            );
          }
          if (WindowsRegistryTracker.isSupported) {
            final regDir = Directory(
              p.join(layout.repoDir(res.repository!.gameReference).path, 'registry'),
            );
            for (final regKey in prefill.registryKeys) {
              registryWatcher.registerKey(
                repositoryId: res.repository!.id,
                keyPath: regKey,
                outputDir: regDir,
              );
            }
          }
          // Apply per-branch file/regedit tracking configs from profile.
          for (final bp in prefill.branches) {
            final existingBranches = await versionEngine.listBranches(
              res.repository!.id,
            );
            if (!existingBranches.any((b) => b.name == bp.name)) {
              await versionEngine.createBranch(
                repositoryId: res.repository!.id,
                branchName: bp.name,
                description: bp.description,
              );
            }
            for (final savePath in bp.existingPaths) {
              await versionEngine.addTrackingTarget(
                repositoryId: res.repository!.id,
                branchName: bp.name,
                path: savePath,
                isDirectory: bp.isDirectory,
                excludePatterns: bp.excludePatterns,
              );
            }
            if (WindowsRegistryTracker.isSupported) {
              final regDir = Directory(
                p.join(
                  layout.repoDir(res.repository!.gameReference).path,
                  'registry',
                ),
              );
              for (final regKey in bp.registryKeys) {
                registryWatcher.registerKey(
                  repositoryId: res.repository!.id,
                  keyPath: regKey,
                  outputDir: regDir,
                );
              }
            }
          }
        }
        await fileTracker.syncWatchesForRepository(res.repository!.id);
      }
      await reloadGames();
      await selectGame(res.game);
      return res.game;
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  Future<Game> addManualGame({
    required String name,
    GameProviderType provider = GameProviderType.manual,
    GamePlatform? platform,
    String? providerId,
    String? installDir,
    String? executablePath,
    String? coverImagePath,
    List<String> initialFilePaths = const [],
    List<String> initialFolderPaths = const [],
    List<String> initialExcludePatterns = const [],
  }) async {
    isBusy = true;
    notifyListeners();
    try {
      final res = await libraryService.addManualGame(
        name: name,
        provider: provider,
        platform: platform,
        providerId: providerId,
        installDir: installDir,
        executablePath: executablePath,
        coverImagePath: coverImagePath,
        initializeRepo: true,
        initialFilePaths: initialFilePaths,
        initialFolderPaths: initialFolderPaths,
        initialExcludePatterns: initialExcludePatterns,
        author: authorName,
      );
      if (res.repository != null) {
        await fileTracker.syncWatchesForRepository(res.repository!.id);
      }
      await reloadGames();
      await selectGame(res.game);
      return res.game;
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  Future<void> updateSelectedGameCover(String sourceImagePath) async {
    final game = selectedGame;
    if (game == null) return;
    await libraryService.updateCoverImage(game, sourceImagePath);
    await reloadGames();
    notifyListeners();
  }

  Future<Game?> updateSelectedGameTags(List<String> tags) async {
    final game = selectedGame;
    if (game == null) return null;
    final updated = await libraryService.updateGameTags(game, tags);
    await reloadGames();
    notifyListeners();
    return updated;
  }

  Future<List<DiscoveredDatabaseGame>> scanSaveDatabase(String rootPath) {
    return saveDatabaseImporter.scanRoot(rootPath);
  }

  Future<DatabaseImportResult> importSaveDatabase(
    List<DiscoveredDatabaseGame> entries, {
    DatabaseImportOptions options = const DatabaseImportOptions(),
  }) async {
    isBusy = true;
    notifyListeners();
    try {
      final res = await saveDatabaseImporter.importGames(
        entries,
        options: options,
      );
      await reloadGames();
      // Keep imported archive repositories paused from auto-tracking.
      for (final repo in await repoDao.getAllRepositories()) {
        final tracked = await repoDao.getTrackedFiles(repo.id);
        final targets = await repoDao.getTrackingTargets(repo.id);
        if (tracked.isEmpty && targets.isEmpty) {
          fileTracker.setRepositoryPaused(repo.id, true);
        }
      }
      if (selectedGame == null && games.isNotEmpty) {
        await selectGame(games.first);
      }
      return res;
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  Future<Game?> migrateSelectedGameToSteam({
    required String steamAppId,
    String? installDir,
    bool fetchCover = true,
    bool overwriteCover = false,
  }) async {
    final game = selectedGame;
    if (game == null) return null;
    final updated = await libraryService.migrateGameToSteam(
      game: game,
      steamAppId: steamAppId,
      installDir: installDir,
      fetchCover: fetchCover,
      overwriteCover: overwriteCover,
    );
    await reloadGames();
    notifyListeners();
    return updated;
  }

  Future<void> deleteSelectedGame() async {
    final game = selectedGame;
    if (game == null) return;
    await libraryService.deleteGame(game.id);
    selectedGame = null;
    selectedRepository = null;
    await _loadSelectedRepositoryDetails();
    await reloadGames();
    if (games.isNotEmpty) {
      await selectGame(games.first);
    }
  }

  Future<void> addTrackedFiles(List<String> filePaths) async {
    final repo = selectedRepository;
    if (repo == null) return;
    for (final path in filePaths) {
      await versionEngine.addTrackedFile(repo.id, path);
    }
    await fileTracker.syncWatchesForRepository(repo.id);
    await fileTracker.refreshRepository(repo.id);
    await reloadGames();
    await _loadSelectedRepositoryDetails();
    notifyListeners();
  }

  Future<void> removeTrackedFile(String trackedFileId) async {
    final repo = selectedRepository;
    if (repo == null) return;
    await versionEngine.removeTrackedFile(repo.id, trackedFileId);
    await fileTracker.syncWatchesForRepository(repo.id);
    await reloadGames();
    await _loadSelectedRepositoryDetails();
    notifyListeners();
  }

  Future<TrackingTarget?> addTrackingTarget({
    required String path,
    String? branchName,
    bool? isDirectory,
    bool autoSnapshot = true,
    List<String> excludePatterns = const [],
  }) async {
    final repo = selectedRepository;
    if (repo == null) return null;
    final target = await versionEngine.addTrackingTarget(
      repositoryId: repo.id,
      branchName: branchName,
      path: path,
      isDirectory: isDirectory,
      autoSnapshot: autoSnapshot,
      excludePatterns: excludePatterns,
    );
    await fileTracker.syncWatchesForRepository(repo.id);
    await reloadGames();
    await _loadSelectedRepositoryDetails();
    notifyListeners();
    return target;
  }

  Future<TrackingTarget?> updateTrackingTarget({
    required String targetId,
    String? branchName,
    bool clearBranchName = false,
    String? path,
    bool? isDirectory,
    bool? autoSnapshot,
    List<String>? excludePatterns,
  }) async {
    final repo = selectedRepository;
    if (repo == null) return null;
    final target = await versionEngine.updateTrackingTarget(
      repositoryId: repo.id,
      targetId: targetId,
      branchName: branchName,
      clearBranchName: clearBranchName,
      path: path,
      isDirectory: isDirectory,
      autoSnapshot: autoSnapshot,
      excludePatterns: excludePatterns,
    );
    await fileTracker.syncWatchesForRepository(repo.id);
    await reloadGames();
    await _loadSelectedRepositoryDetails();
    notifyListeners();
    return target;
  }

  Future<void> removeTrackingTarget(String targetId) async {
    final repo = selectedRepository;
    if (repo == null) return;
    await versionEngine.removeTrackingTarget(repo.id, targetId);
    await fileTracker.syncWatchesForRepository(repo.id);
    await reloadGames();
    await _loadSelectedRepositoryDetails();
    notifyListeners();
  }

  Future<void> refreshTracking() async {
    final repo = selectedRepository;
    if (repo == null) return;
    await fileTracker.refreshRepository(repo.id);
    await reloadGames();
    await _loadSelectedRepositoryDetails();
    notifyListeners();
  }

  Future<Snapshot?> createManualSnapshot({
    String? message,
    OperationType operationType = OperationType.normalSave,
    String? annotationDescription,
    String? provenance,
  }) async {
    final repo = selectedRepository;
    if (repo == null) return null;

    final snap = await versionEngine.createSnapshot(
      repositoryId: repo.id,
      author: authorName,
      message: message?.trim().isEmpty == true ? null : message?.trim(),
      operationType: operationType,
      annotationDescription: annotationDescription?.trim().isEmpty == true
          ? null
          : annotationDescription?.trim(),
      provenance: provenance,
    );
    await reloadGames();
    await _loadSelectedRepositoryDetails();
    notifyListeners();
    return snap;
  }

  Future<Branch?> createBranch(
    String branchName, {
    String? fromSnapshotId,
    String? targetDir,
    String? description,
  }) async {
    final repo = selectedRepository;
    if (repo == null) return null;
    final branch = await versionEngine.createBranch(
      repositoryId: repo.id,
      branchName: branchName,
      fromSnapshotId: fromSnapshotId,
      targetDir: targetDir,
      description: description,
    );
    await _loadSelectedRepositoryDetails();
    notifyListeners();
    return branch;
  }

  Future<Branch?> updateBranchMetadata({
    required String branchName,
    String? targetDir,
    bool clearTargetDir = false,
    String? description,
    bool clearDescription = false,
  }) async {
    final repo = selectedRepository;
    if (repo == null) return null;
    final updated = await versionEngine.updateBranchMetadata(
      repositoryId: repo.id,
      branchName: branchName,
      targetDir: targetDir,
      clearTargetDir: clearTargetDir,
      description: description,
      clearDescription: clearDescription,
    );
    await _loadSelectedRepositoryDetails();
    notifyListeners();
    return updated;
  }

  Future<Snapshot?> updateSnapshotAnnotation({
    required String snapshotId,
    required String description,
    String? message,
    OperationType? operationType,
    String? provenance,
  }) async {
    final repo = selectedRepository;
    if (repo == null) return null;
    final updated = await versionEngine.updateSnapshotAnnotation(
      repositoryId: repo.id,
      snapshotId: snapshotId,
      description: description,
      message: message,
      operationType: operationType,
      author: authorName,
      provenance: provenance,
    );
    await _loadSelectedRepositoryDetails();
    notifyListeners();
    return updated;
  }

  Future<({int reparentedChildren, int deletedObjects})?> deleteSnapshot(
    String snapshotId, {
    bool allowDeleteBranchHead = false,
    bool gcUnreferencedObjects = true,
  }) async {
    final repo = selectedRepository;
    if (repo == null) return null;
    final res = await versionEngine.deleteSnapshot(
      repositoryId: repo.id,
      snapshotId: snapshotId,
      allowDeleteBranchHead: allowDeleteBranchHead,
      gcUnreferencedObjects: gcUnreferencedObjects,
    );
    await reloadGames();
    await _loadSelectedRepositoryDetails();
    notifyListeners();
    return res;
  }

  // --- Game Pattern Definitions ---

  Future<void> saveGamePattern(GamePatternDefinition pattern) async {
    await repoDao.upsertGamePattern(pattern);
    gamePatterns = await repoDao.getAllGamePatterns();
    notifyListeners();
  }

  Future<void> deleteGamePattern(String patternId) async {
    await repoDao.deleteGamePattern(patternId);
    gamePatterns = await repoDao.getAllGamePatterns();
    notifyListeners();
  }

  Future<List<({GamePatternDefinition pattern, String resolvedPath, bool exists})>>
      detectMatchingPatterns({bool currentPlatformOnly = true}) async {
    final currentOs = PatternMatcher.currentPlatformTag;
    final results = <({
      GamePatternDefinition pattern,
      String resolvedPath,
      bool exists,
    })>[];
    for (final pattern in gamePatterns) {
      if (currentPlatformOnly && !pattern.matchesPlatform(currentOs)) {
        continue;
      }
      results.add(await PatternMatcher.evaluatePattern(pattern));
    }
    return results;
  }

  // --- Export / Import ---

  Future<File?> exportSelectedHistoryJson(String destinationFilePath) async {
    final game = selectedGame;
    final repo = selectedRepository;
    if (game == null || repo == null) return null;
    return exportService.exportHistoryJson(
      game: game,
      repository: repo,
      snapshots: snapshots,
      destinationFilePath: destinationFilePath,
    );
  }

  Future<int> exportSnapshotFiles(
    Snapshot snapshot,
    String destinationDirPath,
  ) async {
    final repo = selectedRepository;
    if (repo == null) return 0;
    return exportService.exportSnapshotFiles(
      repository: repo,
      snapshot: snapshot,
      destinationDirPath: destinationDirPath,
    );
  }

  Future<File> exportGamePatternsJson(String destinationFilePath) {
    return exportService.exportGamePatternsJson(
      patterns: gamePatterns,
      destinationFilePath: destinationFilePath,
    );
  }

  Future<int> importGamePatternsJson(String sourceFilePath) async {
    final imported = await exportService.importGamePatternsJson(sourceFilePath);
    for (final pattern in imported) {
      await repoDao.upsertGamePattern(pattern.copyWith(isBuiltIn: false));
    }
    gamePatterns = await repoDao.getAllGamePatterns();
    notifyListeners();
    return imported.length;
  }

  // --- On-Demand Lua Snapshot Viewer ---

  String? computeSelectedGameViewerKey({Snapshot? snapshot}) {
    final game = selectedGame;
    if (game == null) return null;
    return LuaViewerService.computeViewerKey(game, snapshot: snapshot);
  }

  Future<LuaViewerScript> importLuaViewerScript(String sourceFilePath) {
    return luaViewerService.importScript(sourceFilePath);
  }

  Future<File?> exportShareBundle({
    required String scope,
    required String destinationFilePath,
    Snapshot? singleSnapshot,
    String? branchName,
  }) async {
    final game = selectedGame;
    final repo = selectedRepository;
    if (game == null || repo == null) return null;

    List<Snapshot> exportSnaps;
    List<Branch> exportBranches;
    if (scope == 'snapshot' && singleSnapshot != null) {
      exportSnaps = [singleSnapshot];
      exportBranches = const [];
    } else if (scope == 'branch' && branchName != null) {
      exportSnaps = await versionEngine.getBranchHistory(repo.id, branchName);
      exportBranches = branches.where((b) => b.name == branchName).toList();
    } else {
      exportSnaps = snapshots;
      exportBranches = branches;
    }

    return exportService.exportShareBundle(
      scope: scope,
      game: game,
      repository: repo,
      snapshots: exportSnaps,
      branches: exportBranches,
      destinationFilePath: destinationFilePath,
    );
  }

  Future<int> importShareBundle(String sourceFilePath) async {
    final repo = selectedRepository;
    if (repo == null) return 0;
    final parsed = await exportService.parseAndRestoreShareBundle(
      sourceFilePath: sourceFilePath,
      targetRepository: repo,
    );
    for (final snap in parsed.snapshots) {
      final exists = await repoDao.getSnapshotById(snap.id);
      if (exists == null) {
        await repoDao.insertSnapshot(snap);
      }
    }
    for (final b in parsed.branches) {
      await repoDao.upsertBranch(b);
    }
    await _loadSelectedRepositoryDetails();
    notifyListeners();
    return parsed.snapshots.length;
  }

  Future<List<String>> exportSnapshotWithPattern({
    required Snapshot snapshot,
    required String destinationDirPath,
    required String pattern,
  }) async {
    final repo = selectedRepository;
    if (repo == null) return const [];
    return exportService.exportWithPattern(
      repository: repo,
      snapshot: snapshot,
      destinationDirPath: destinationDirPath,
      pattern: pattern,
    );
  }

  String? suggestSelectedGameWebRepoName() {
    final game = selectedGame;
    if (game == null) return null;
    return WebExportService.suggestRepoName(game);
  }

  Future<WebExportResult?> exportSelectedGameWebSite(
    WebExportOptions options,
  ) async {
    final game = selectedGame;
    final repo = selectedRepository;
    if (game == null || repo == null) return null;
    return webExportService.exportStaticSite(
      game: game,
      repository: repo,
      allBranches: branches,
      allSnapshots: snapshots,
      options: options,
    );
  }

  Future<String> publishWebExportToGitHub({
    required Directory exportedDir,
    required String repoName,
    bool isPublic = true,
  }) {
    return webExportService.publishWithGitHubCli(
      exportedDir: exportedDir,
      repoName: repoName,
      isPublic: isPublic,
    );
  }

  Future<LuaViewerResult?> matchAndRunLuaViewer(Snapshot snapshot) async {
    final game = selectedGame;
    final repo = selectedRepository;
    if (game == null) return null;

    final objectStore =
        repo != null ? layout.objectStoreFor(repo.gameReference) : null;
    return previewerPluginRegistry.matchAndRun(
      game: game,
      snapshot: snapshot,
      objectStore: objectStore,
    );
  }

  Future<BranchSwitchPlan?> previewBranchSwitch(String targetBranch) async {
    final repo = selectedRepository;
    if (repo == null) return null;
    return versionEngine.previewBranchSwitch(repo.id, targetBranch);
  }

  Future<void> switchBranch(
    String targetBranch, {
    bool confirmOverwrite = false,
  }) async {
    final repo = selectedRepository;
    if (repo == null) return;
    await versionEngine.switchBranch(
      repositoryId: repo.id,
      targetBranchName: targetBranch,
      confirmOverwrite: confirmOverwrite,
    );
    await fileTracker.syncWatchesForRepository(repo.id);
    await reloadGames();
    await _loadSelectedRepositoryDetails();
    notifyListeners();
  }

  bool get isSelectedGamePaused {
    final repo = selectedRepository;
    if (repo == null) return false;
    return fileTracker.isRepositoryPaused(repo.id);
  }

  void togglePauseSelectedGame() {
    final repo = selectedRepository;
    if (repo == null) return;
    fileTracker.setRepositoryPaused(
      repo.id,
      !fileTracker.isRepositoryPaused(repo.id),
    );
    notifyListeners();
  }

  Future<Branch?> renameBranch(String oldName, String newName) async {
    final repo = selectedRepository;
    if (repo == null) return null;
    final renamed = await versionEngine.renameBranch(
      repositoryId: repo.id,
      oldName: oldName,
      newName: newName,
    );
    await _loadSelectedRepositoryDetails();
    notifyListeners();
    return renamed;
  }

  Future<Snapshot?> restoreSnapshot(
    String snapshotId, {
    bool confirmOverwrite = false,
    bool createBranchIfNotHead = false,
    String? newBranchName,
  }) async {
    final repo = selectedRepository;
    if (repo == null) return null;
    // Save current HEAD so "Undo last restore" can jump right back.
    final activeBranch = branches
        .where((b) => b.name == repo.currentBranch)
        .firstOrNull;
    if (activeBranch != null && activeBranch.headSnapshotId != snapshotId) {
      lastRestoreSnapshotId = activeBranch.headSnapshotId;
    }
    final snap = await versionEngine.restoreSnapshot(
      repositoryId: repo.id,
      snapshotId: snapshotId,
      author: authorName,
      confirmOverwrite: confirmOverwrite,
      createBranchIfNotHead: createBranchIfNotHead,
      newBranchName: newBranchName,
    );
    await reloadGames();
    await _loadSelectedRepositoryDetails();
    notifyListeners();
    return snap;
  }

  Future<Snapshot?> undoLastRestore() async {
    final targetId = lastRestoreSnapshotId;
    if (targetId == null) return null;
    lastRestoreSnapshotId = null;
    return restoreSnapshot(targetId, confirmOverwrite: true);
  }

  Future<Snapshot?> toggleSnapshotPinned(Snapshot snapshot) async {
    final repo = selectedRepository;
    if (repo == null) return null;
    final updated = await versionEngine.setSnapshotPinned(
      repositoryId: repo.id,
      snapshotId: snapshot.id,
      isPinned: !snapshot.isPinned,
    );
    await _loadSelectedRepositoryDetails();
    notifyListeners();
    return updated;
  }

  Future<Snapshot?> updateSnapshotTags(
    String snapshotId,
    List<String> tags,
  ) async {
    final repo = selectedRepository;
    if (repo == null) return null;
    final updated = await versionEngine.setSnapshotTags(
      repositoryId: repo.id,
      snapshotId: snapshotId,
      tags: tags,
    );
    await _loadSelectedRepositoryDetails();
    notifyListeners();
    return updated;
  }

  void updateRetentionPolicy(RetentionPolicy policy) {
    retentionPolicy = policy;
    notifyListeners();
  }

  Future<({int prunedSnapshots, int deletedObjects})?> runRetentionPolicyNow() async {
    final repo = selectedRepository;
    if (repo == null) return null;
    final res = await versionEngine.applyRetentionPolicy(
      repositoryId: repo.id,
      policy: retentionPolicy,
    );
    await _loadSelectedRepositoryDetails();
    notifyListeners();
    return res;
  }

  Future<int> cleanUnusedBlobs() async {
    final repo = selectedRepository;
    if (repo == null) return 0;
    final removed = await versionEngine.collectGarbage(repo.id);
    await _loadSelectedRepositoryDetails();
    notifyListeners();
    return removed;
  }

  Future<({int migratedCount, int bytesSaved})?>
      migrateSelectedRepositoryCompression() async {
    final repo = selectedRepository;
    if (repo == null) return null;
    final res = await versionEngine.migrateRepositoryCompression(repo.id);
    await reloadGames();
    await _loadSelectedRepositoryDetails();
    notifyListeners();
    return res;
  }

  Future<String> diffFileContent({
    required SnapshotFileEntry? before,
    required SnapshotFileEntry? after,
  }) async {
    final repo = selectedRepository;
    if (repo == null) return 'No repository selected.';
    return versionEngine.diffFileContent(
      repositoryId: repo.id,
      before: before,
      after: after,
    );
  }

  Future<({List<String> included, List<String> excluded})> dryRunTrackingRules({
    required String directoryPath,
    required List<String> excludePatterns,
  }) {
    return versionEngine.dryRunTrackingRules(
      directoryPath: directoryPath,
      excludePatterns: excludePatterns,
    );
  }

  SnapshotDiff diffSnapshots(Snapshot base, Snapshot target) {
    return versionEngine.diffSnapshots(base, target);
  }

  Future<IntegrityReport?> verifySelectedRepositoryIntegrity() async {
    final repo = selectedRepository;
    if (repo == null) return null;
    return versionEngine.verifyRepositoryIntegrity(repo.id);
  }

  void updateSettings({
    String? newAuthor,
    bool? newAutoSnapshotEnabled,
    int? newDebounceSeconds,
    bool? newTrackRegistryOnlyWhenActiveGame,
    bool? newFollowRunningSteamGame,
    bool? newRunInBackgroundOnClose,
    bool? newMinimizeToTray,
  }) {
    if (newFollowRunningSteamGame != null) {
      followRunningSteamGame = newFollowRunningSteamGame;
      steamRunningGameService.setEnabled(followRunningSteamGame);
    }
    if (newTrackRegistryOnlyWhenActiveGame != null) {
      trackRegistryOnlyWhenActiveGame = newTrackRegistryOnlyWhenActiveGame;
      registryWatcher.onlyWhenActiveGame = trackRegistryOnlyWhenActiveGame;
    }
    if (newAuthor != null && newAuthor.trim().isNotEmpty) {
      authorName = newAuthor.trim();
      fileTracker.defaultAuthor = authorName;
    }
    if (newAutoSnapshotEnabled != null) {
      autoSnapshotEnabled = newAutoSnapshotEnabled;
      fileTracker.autoSnapshotEnabled = autoSnapshotEnabled;
    }
    if (newDebounceSeconds != null && newDebounceSeconds >= 1) {
      autoSnapshotDebounceSeconds = newDebounceSeconds;
      minIntervalRule = minIntervalRule.copyWith(
        config: {'seconds': autoSnapshotDebounceSeconds},
        updatedAt: DateTime.now().toUtc(),
      );
      fileTracker.autoSnapshotDebounce =
          Duration(seconds: autoSnapshotDebounceSeconds);
      fileTracker.minIntervalRule = minIntervalRule;
      repoDao.upsertTriggerRule(minIntervalRule);
    }
    if (newRunInBackgroundOnClose != null) {
      runInBackgroundOnClose = newRunInBackgroundOnClose;
      trayService?.updateBehavior(
        newRunInBackgroundOnClose: runInBackgroundOnClose,
      );
    }
    if (newMinimizeToTray != null) {
      minimizeToTray = newMinimizeToTray;
      trayService?.updateBehavior(newMinimizeToTray: minimizeToTray);
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _trackerSub?.cancel();
    trayService?.dispose();
    steamRunningGameService.dispose();
    registryWatcher.dispose();
    fileTracker.dispose();
    dbHelper.close();
    super.dispose();
  }
}
