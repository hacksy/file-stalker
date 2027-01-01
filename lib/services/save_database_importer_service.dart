import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../domain/models/annotation.dart';
import '../domain/models/branch.dart';
import '../domain/models/game.dart';
import '../domain/models/snapshot.dart';
import '../persistence/game_dao.dart';
import '../persistence/object_store.dart';
import '../persistence/repository_dao.dart';
import '../persistence/repository_layout.dart';
import 'version_engine.dart';

class DiscoveredSaveFile {
  final String path;
  final String fileName;
  final String saveType; // e.g. 'sav', 'srm', 'flash'
  final String? embeddedMd5;
  final int? sequence;

  const DiscoveredSaveFile({
    required this.path,
    required this.fileName,
    required this.saveType,
    this.embeddedMd5,
    this.sequence,
  });
}

class DiscoveredDatabaseGame {
  final String systemName;
  final String gameName;
  final String directoryPath;
  final GameProviderType provider;
  final String? viewerKey;
  final List<DiscoveredSaveFile> files;

  const DiscoveredDatabaseGame({
    required this.systemName,
    required this.gameName,
    required this.directoryPath,
    required this.provider,
    this.viewerKey,
    required this.files,
  });

  Set<String> get saveTypes => files.map((f) => f.saveType).toSet();
}

class DatabaseImportOptions {
  final bool branchPerSaveType;
  final List<String> extraTags;
  final String author;
  final Set<String>? onlySystems;

  const DatabaseImportOptions({
    this.branchPerSaveType = true,
    this.extraTags = const [],
    this.author = 'Importer',
    this.onlySystems,
  });
}

class DatabaseImportResult {
  final int importedGames;
  final int importedSnapshots;
  final int skippedGames;

  const DatabaseImportResult({
    required this.importedGames,
    required this.importedSnapshots,
    required this.skippedGames,
  });
}

/// Scans and imports structured save-file archives laid out as:
/// ```
/// <root>/
///   <System Name>/
///     <Game Name (Region)>/
///       <Game>.<optional-md5>.<ext>.<optional-seq>
/// ```
/// Never modifies source files; stores snapshots deduplicated and compressed
/// inside File Stalker's content-addressed object store.
class SaveDatabaseImporterService {
  static const _uuid = Uuid();
  static final _md5Regex = RegExp(r'\.([a-fA-F0-9]{32})\.');
  static final _seqSuffixRegex = RegExp(r'\.(\d{2,10})$');

  final GameDao _gameDao;
  final RepositoryDao _repoDao;
  final RepositoryLayout _layout;
  final VersionEngine _versionEngine;

  SaveDatabaseImporterService({
    required this._gameDao,
    required this._repoDao,
    required this._layout,
    required this._versionEngine,
  });

  /// Scans [rootPath] and returns discovered `<System>/<Game>` entries with
  /// parsed save types, optional embedded MD5 hashes, and sorted sequences.
  Future<List<DiscoveredDatabaseGame>> scanRoot(String rootPath) async {
    final root = Directory(rootPath);
    if (!await root.exists()) return const [];

    final discovered = <DiscoveredDatabaseGame>[];

    await for (final sysEntity in root.list()) {
      if (sysEntity is! Directory) continue;
      final sysName = p.basename(sysEntity.path);
      if (sysName.startsWith('.')) continue;

      final provider = _inferProvider(sysName);

      await for (final gameEntity in sysEntity.list()) {
        if (gameEntity is! Directory) continue;
        final gameName = p.basename(gameEntity.path);
        if (gameName.startsWith('.')) continue;

        final files = <DiscoveredSaveFile>[];
        String? foundMd5;

        await for (final fileEntity in gameEntity.list()) {
          if (fileEntity is! File) continue;
          final fileName = p.basename(fileEntity.path);
          if (_shouldIgnoreFile(fileName)) continue;

          final parsed = parseSaveFileName(fileEntity.path, fileName);
          if (parsed.embeddedMd5 != null && foundMd5 == null) {
            foundMd5 = parsed.embeddedMd5;
          }
          files.add(parsed);
        }

        if (files.isEmpty) continue;

        files.sort((a, b) {
          final typeCmp = a.saveType.compareTo(b.saveType);
          if (typeCmp != 0) return typeCmp;
          if (a.sequence != null && b.sequence != null) {
            return a.sequence!.compareTo(b.sequence!);
          }
          return a.fileName.compareTo(b.fileName);
        });

        discovered.add(DiscoveredDatabaseGame(
          systemName: sysName,
          gameName: gameName,
          directoryPath: gameEntity.path,
          provider: provider,
          viewerKey: foundMd5 != null ? 'md5:$foundMd5' : null,
          files: files,
        ));
      }
    }

    discovered.sort((a, b) {
      final sysCmp = a.systemName.compareTo(b.systemName);
      if (sysCmp != 0) return sysCmp;
      return a.gameName.compareTo(b.gameName);
    });
    return discovered;
  }

  /// Strips trailing numeric sequence suffix(es) so incrementing archive files
  /// normalize to one logical filename across snapshots:
  /// - `Arcana (USA).sav.00001` -> `Arcana (USA).sav`
  /// - `Donkey Kong Country (USA).sav.00.001` -> `Donkey Kong Country (USA).sav`
  /// - `Game.08922d2bdc6c80d56ddf50836ccad77c.flash.00000002` -> `Game.08922d2bdc6c80d56ddf50836ccad77c.flash`
  static String normalizeFileName(String fileName) {
    var working = fileName;
    while (true) {
      final m = _seqSuffixRegex.firstMatch(working);
      if (m == null) break;
      working = working.substring(0, m.start);
    }
    return working.isEmpty ? fileName : working;
  }

  /// Parses an archive save filename such as:
  /// - `SNK Gals' Fighters (USA).08922d2bdc6c80d56ddf50836ccad77c.flash.00000001`
  /// - `Arcana (USA).sav.00001`
  /// - `Donkey Kong Country (USA).sav.00.001`
  static DiscoveredSaveFile parseSaveFileName(String fullPath, String fileName) {
    final md5Match = _md5Regex.firstMatch(fileName);
    final md5 = md5Match?.group(1)?.toLowerCase();

    int? seq;
    final seqMatch = _seqSuffixRegex.firstMatch(fileName);
    if (seqMatch != null) {
      seq = int.tryParse(seqMatch.group(1)!);
    }

    final normalized = normalizeFileName(fileName);
    final ext = p.extension(normalized).replaceFirst('.', '').toLowerCase();
    final saveType = ext.isEmpty ? 'save' : ext;

    return DiscoveredSaveFile(
      path: fullPath,
      fileName: fileName,
      saveType: saveType,
      embeddedMd5: md5,
      sequence: seq,
    );
  }

  /// Imports [entries] into File Stalker's database and object store.
  Future<DatabaseImportResult> importGames(
    List<DiscoveredDatabaseGame> entries, {
    DatabaseImportOptions options = const DatabaseImportOptions(),
  }) async {
    var importedGames = 0;
    var importedSnapshots = 0;
    var skippedGames = 0;

    for (final entry in entries) {
      if (options.onlySystems != null &&
          !options.onlySystems!.contains(entry.systemName)) {
        skippedGames++;
        continue;
      }

      final providerId = '${_slug(entry.systemName)}:${_slug(entry.gameName)}';
      final existing = await _gameDao.getGameByProvider(
        GameProviderType.manual,
        providerId,
      );
      if (existing != null) {
        skippedGames++;
        continue;
      }

      final sysTag = _slug(entry.systemName);
      final baseTags = <String>{
        sysTag,
        ...options.extraTags
            .map((t) => t.trim().toLowerCase())
            .where((t) => t.isNotEmpty),
      }.toList()
        ..sort();

      final game = Game(
        id: _uuid.v4(),
        name: entry.gameName,
        provider: GameProviderType.manual,
        providerId: providerId,
        installDir: entry.directoryPath,
        platform: _currentPlatform(),
        compressBlobs: true,
        tags: baseTags,
        createdAt: DateTime.now().toUtc(),
      );
      await _gameDao.insertGame(game);

      final init = await _versionEngine.initializeRepository(
        game: game,
        author: options.author,
      );
      final repo = init.repository;
      final objectStore = _layout.objectStoreFor(repo.gameReference);

      final multipleTypes = entry.saveTypes.length > 1;
      final branchHeadIds = <String, String>{
        VersionEngine.defaultBranchName: init.initialSnapshot.id,
      };
      var step = 0;

      for (final file in entry.files) {
        step++;
        final branchName = (options.branchPerSaveType && multipleTypes)
            ? file.saveType
            : VersionEngine.defaultBranchName;

        if (!branchHeadIds.containsKey(branchName)) {
          final branch = Branch(
            repositoryId: repo.id,
            name: branchName,
            headSnapshotId: init.initialSnapshot.id,
            description: 'Imported ${file.saveType} saves (${entry.systemName})',
            createdAt: DateTime.now().toUtc(),
          );
          await _repoDao.upsertBranch(branch);
          await _layout.writeBranchRef(repo.gameReference, branch);
          branchHeadIds[branchName] = init.initialSnapshot.id;
        }

        final stored = await objectStore.storeFile(
          File(file.path),
          compress: true,
        );
        final parentId = branchHeadIds[branchName]!;
        final ts = DateTime.now().toUtc().add(Duration(milliseconds: step));
        final msg = file.sequence != null
            ? 'Imported ${file.saveType} #${file.sequence}'
            : 'Imported ${file.fileName}';
        final snapId = ObjectStore.computeStringHash(
          'import:${repo.id}:$branchName:$parentId:${file.fileName}:${stored.hash}:$step',
        );

        final normalizedName = normalizeFileName(file.fileName);
        final snapshot = Snapshot(
          id: snapId,
          repositoryId: repo.id,
          parentId: parentId,
          timestamp: ts,
          branch: branchName,
          author: options.author,
          message: msg,
          tags: [...baseTags, file.saveType].toSet().toList()..sort(),
          fileTree: [
            SnapshotFileEntry(
              relativeId: normalizedName,
              originalPath: p.join(p.dirname(file.path), normalizedName),
              fileName: normalizedName,
              sha256Hash: stored.hash,
              fileSize: stored.size,
            ),
          ],
          annotation: SnapshotAnnotation(
            id: ObjectStore.computeStringHash('ann:$snapId'),
            snapshotId: snapId,
            description: 'Imported from ${entry.systemName} / ${entry.gameName}',
            author: options.author,
            operationType: OperationType.importedSave,
            timestamp: ts,
            provenance: 'SaveDatabaseImporter',
          ),
        );

        await _repoDao.insertSnapshot(snapshot);
        branchHeadIds[branchName] = snapId;

        final updatedBranch = (await _repoDao.getBranch(repo.id, branchName))!
            .copyWith(headSnapshotId: snapId);
        await _repoDao.upsertBranch(updatedBranch);
        await _layout.writeBranchRef(repo.gameReference, updatedBranch);
        importedSnapshots++;
      }

      await _gameDao.updateGame(game.copyWith(
        repositoryStatus: RepositoryStatus.initialized,
        lastSnapshotAt: DateTime.now().toUtc(),
      ));
      importedGames++;
    }

    return DatabaseImportResult(
      importedGames: importedGames,
      importedSnapshots: importedSnapshots,
      skippedGames: skippedGames,
    );
  }

  static bool _shouldIgnoreFile(String fileName) {
    final lower = fileName.toLowerCase();
    return lower.startsWith('.') ||
        lower == 'thumbs.db' ||
        lower == 'desktop.ini' ||
        lower.endsWith('.md') ||
        lower.endsWith('.txt');
  }

  static GameProviderType _inferProvider(String systemName) {
    final lower = systemName.toLowerCase();
    if (lower == 'steam') return GameProviderType.steam;
    if (lower == 'pc') return GameProviderType.standalone;
    return GameProviderType.emulator;
  }

  static GamePlatform _currentPlatform() {
    if (Platform.isWindows) return GamePlatform.windows;
    if (Platform.isMacOS) return GamePlatform.macos;
    if (Platform.isLinux) return GamePlatform.linux;
    if (Platform.isAndroid) return GamePlatform.android;
    return GamePlatform.other;
  }

  static String _slug(String input) {
    return input
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
  }
}
