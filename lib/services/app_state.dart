import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../domain/models/annotation.dart';
import '../domain/models/branch.dart';
import '../domain/models/game.dart';
import '../domain/models/repository.dart';
import '../domain/models/snapshot.dart';
import '../domain/models/tracked_file.dart';
import '../persistence/database_helper.dart';
import '../persistence/game_dao.dart';
import '../persistence/repository_dao.dart';
import '../persistence/repository_layout.dart';
import 'background_tray_service.dart';
import 'file_tracker_service.dart';
import 'game_library_service.dart';
import 'steam_discovery_service.dart';
import 'version_engine.dart';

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

  StreamSubscription<TrackerEvent>? _trackerSub;

  bool isInitialized = false;
  bool isBusy = false;
  String? lastNotification;

  List<Game> games = [];
  Game? selectedGame;
  GameRepository? selectedRepository;
  List<TrackedFile> trackedFiles = [];
  List<Snapshot> snapshots = [];
  List<Branch> branches = [];
  bool hasPendingChanges = false;

  String authorName = 'Player';
  bool autoSnapshotEnabled = true;
  int autoSnapshotDebounceSeconds = 2;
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
    );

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

    if (enableDesktopTray && Platform.isWindows) {
      trayService = BackgroundTrayService(this)
        ..runInBackgroundOnClose = runInBackgroundOnClose
        ..minimizeToTray = minimizeToTray;
      await trayService!.initialize();
    }

    isInitialized = true;
    notifyListeners();
  }

  Future<void> reloadGames() async {
    games = await libraryService.listGames();
    if (selectedGame != null) {
      final refreshed =
          games.where((g) => g.id == selectedGame!.id).firstOrNull;
      selectedGame = refreshed;
    }
    notifyListeners();
  }

  Future<void> selectGame(Game game) async {
    selectedGame = game;
    selectedRepository = await libraryService.getRepositoryForGame(game.id);
    await _loadSelectedRepositoryDetails();
    notifyListeners();
  }

  Future<void> _loadSelectedRepositoryDetails() async {
    final repo = selectedRepository;
    if (repo == null) {
      trackedFiles = [];
      snapshots = [];
      branches = [];
      hasPendingChanges = false;
      return;
    }

    selectedRepository = await repoDao.getRepositoryById(repo.id) ?? repo;
    trackedFiles = await repoDao.getTrackedFiles(repo.id);
    snapshots = await versionEngine.getAllSnapshots(repo.id);
    branches = await versionEngine.listBranches(repo.id);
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
    String? installDir,
    String? executablePath,
    String? coverImagePath,
    List<String> initialFilePaths = const [],
  }) async {
    isBusy = true;
    notifyListeners();
    try {
      final res = await libraryService.addManualGame(
        name: name,
        installDir: installDir,
        executablePath: executablePath,
        coverImagePath: coverImagePath,
        initializeRepo: true,
        initialFilePaths: initialFilePaths,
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
  }) async {
    final repo = selectedRepository;
    if (repo == null) return null;
    final branch = await versionEngine.createBranch(
      repositoryId: repo.id,
      branchName: branchName,
      fromSnapshotId: fromSnapshotId,
    );
    await _loadSelectedRepositoryDetails();
    notifyListeners();
    return branch;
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

  Future<Snapshot?> restoreSnapshot(
    String snapshotId, {
    bool confirmOverwrite = false,
  }) async {
    final repo = selectedRepository;
    if (repo == null) return null;
    final snap = await versionEngine.restoreSnapshot(
      repositoryId: repo.id,
      snapshotId: snapshotId,
      author: authorName,
      confirmOverwrite: confirmOverwrite,
    );
    await reloadGames();
    await _loadSelectedRepositoryDetails();
    notifyListeners();
    return snap;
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
    bool? newRunInBackgroundOnClose,
    bool? newMinimizeToTray,
  }) {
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
      fileTracker.autoSnapshotDebounce =
          Duration(seconds: autoSnapshotDebounceSeconds);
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
    fileTracker.dispose();
    dbHelper.close();
    super.dispose();
  }
}
