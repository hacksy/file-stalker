import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../domain/models/annotation.dart';
import '../domain/models/branch.dart';
import '../domain/models/game.dart';
import '../domain/models/game_pattern.dart';
import '../domain/models/repository.dart';
import '../domain/models/snapshot.dart';
import '../persistence/repository_layout.dart';

/// Exports snapshot files, repository history metadata, and game pattern
/// definitions to local JSON files or archive folders.
class ExportService {
  final RepositoryLayout _layout;

  ExportService(this._layout);

  /// Exports a repository's metadata, snapshots, and annotations to a JSON file.
  Future<File> exportHistoryJson({
    required Game game,
    required GameRepository repository,
    required List<Snapshot> snapshots,
    required String destinationFilePath,
  }) async {
    final payload = {
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'game': {
        'id': game.id,
        'name': game.name,
        'provider': game.provider.id,
        'providerId': game.providerId,
        'platform': game.platform.id,
        'installDir': game.installDir,
      },
      'repository': repository.toMap(),
      'snapshots': snapshots
          .map((s) => {
                'id': s.id,
                'parentId': s.parentId,
                'timestamp': s.timestamp.toUtc().toIso8601String(),
                'branch': s.branch,
                'author': s.author,
                'message': s.message,
                'isOrigin': s.isOrigin,
                'fileTree': s.fileTree.map((e) => e.toJson()).toList(),
                'annotation': s.annotation?.toJson(),
              })
          .toList(),
    };

    final file = File(destinationFilePath);
    await file.parent.create(recursive: true);
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(payload),
    );
    return file;
  }

  /// Restores/copies every file in [snapshot] from the content-addressed
  /// object store into [destinationDirPath] without modifying tracked files.
  ///
  /// Preserves relative subdirectory structure when [baseDirPath] (or a common
  /// root across snapshot entries) is known so identically named files in
  /// different subfolders never collide.
  ///
  /// Returns the number of exported files.
  Future<int> exportSnapshotFiles({
    required GameRepository repository,
    required Snapshot snapshot,
    required String destinationDirPath,
    String? baseDirPath,
  }) async {
    final destDir = Directory(destinationDirPath);
    await destDir.create(recursive: true);
    final objectStore = _layout.objectStoreFor(repository.gameReference);

    final commonRoot = baseDirPath ?? _commonParentDir(snapshot.fileTree);

    var count = 0;
    for (final entry in snapshot.fileTree) {
      final relPath = _relativeExportPath(entry, commonRoot);
      final outPath = p.join(destDir.path, relPath);
      await objectStore.restoreObjectToPath(entry.sha256Hash, outPath);
      count++;
    }
    return count;
  }

  String? _commonParentDir(List<SnapshotFileEntry> entries) {
    if (entries.isEmpty) return null;
    var commonParts = p.split(p.dirname(p.normalize(entries.first.originalPath)));
    for (var i = 1; i < entries.length; i++) {
      final parts = p.split(p.dirname(p.normalize(entries[i].originalPath)));
      var j = 0;
      while (j < commonParts.length && j < parts.length && commonParts[j] == parts[j]) {
        j++;
      }
      commonParts = commonParts.sublist(0, j);
      if (commonParts.isEmpty) return null;
    }
    if (commonParts.isEmpty) return null;
    return p.joinAll(commonParts);
  }

  String _relativeExportPath(SnapshotFileEntry entry, String? commonRoot) {
    if (commonRoot != null && commonRoot.isNotEmpty) {
      final normPath = p.normalize(entry.originalPath);
      if (p.isWithin(commonRoot, normPath)) {
        return p.relative(normPath, from: commonRoot);
      }
      if (p.equals(p.dirname(normPath), commonRoot)) {
        return entry.fileName;
      }
    }
    return entry.fileName;
  }

  /// Exports game pattern definitions to a portable JSON file.
  Future<File> exportGamePatternsJson({
    required List<GamePatternDefinition> patterns,
    required String destinationFilePath,
  }) async {
    final payload = {
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'version': 1,
      'patterns': patterns.map((p) => p.toJson()).toList(),
    };

    final file = File(destinationFilePath);
    await file.parent.create(recursive: true);
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(payload),
    );
    return file;
  }

  /// Imports game pattern definitions from a JSON file previously created by
  /// [exportGamePatternsJson].
  Future<List<GamePatternDefinition>> importGamePatternsJson(
    String sourceFilePath,
  ) async {
    final file = File(sourceFilePath);
    final content = await file.readAsString();
    final decoded = jsonDecode(content);
    if (decoded is Map<String, dynamic> && decoded['patterns'] is List) {
      return (decoded['patterns'] as List)
          .whereType<Map<String, dynamic>>()
          .map(GamePatternDefinition.fromJson)
          .toList();
    }
    return const [];
  }

  /// Exports snapshot files using a custom filename pattern supporting:
  /// - `{filename}`: base name without extension
  /// - `{ext}`: extension including leading dot (e.g. `.sav`)
  /// - `{name}`: full original file name
  /// - `{branch}`: snapshot branch name
  /// - `{snapshot}`: 8-char snapshot id
  /// - `{autoincrement}` or `{autoincrement:N}` / `{index:N}`: 1-based counter
  ///   zero-padded to `N` digits (defaults to 5 digits for `{autoincrement}`).
  ///
  /// Example: `filexx` with pattern `{filename}{autoincrement:5}{ext}` over
  /// 10 files exports `filexx00001` .. `filexx00010`.
  Future<List<String>> exportWithPattern({
    required GameRepository repository,
    required Snapshot snapshot,
    required String destinationDirPath,
    required String pattern,
    int startIndex = 1,
  }) async {
    final destDir = Directory(destinationDirPath);
    await destDir.create(recursive: true);
    final objectStore = _layout.objectStoreFor(repository.gameReference);

    final writtenPaths = <String>[];
    for (var i = 0; i < snapshot.fileTree.length; i++) {
      final entry = snapshot.fileTree[i];
      final outName = formatExportFileName(
        pattern: pattern,
        originalFileName: entry.fileName,
        branch: snapshot.branch,
        snapshotShortId: snapshot.id.length >= 8
            ? snapshot.id.substring(0, 8)
            : snapshot.id,
        index: startIndex + i,
      );
      final outPath = p.join(destDir.path, outName);
      await objectStore.restoreObjectToPath(entry.sha256Hash, outPath);
      writtenPaths.add(outPath);
    }
    return writtenPaths;
  }

  /// Formats a single exported file name using [pattern] tokens.
  static String formatExportFileName({
    required String pattern,
    required String originalFileName,
    required String branch,
    required String snapshotShortId,
    required int index,
  }) {
    final baseName = p.basenameWithoutExtension(originalFileName);
    final ext = p.extension(originalFileName);

    var out = pattern
        .replaceAll('{filename}', baseName)
        .replaceAll('{name}', originalFileName)
        .replaceAll('{ext}', ext)
        .replaceAll('{branch}', branch)
        .replaceAll('{snapshot}', snapshotShortId);

    out = out.replaceAllMapped(
      RegExp(r'\{(autoincrement|index|n)(?::(\d+))?\}'),
      (m) {
        final token = m.group(1)!;
        final widthRaw = m.group(2);
        final width = widthRaw != null
            ? int.tryParse(widthRaw) ?? 5
            : (token == 'autoincrement' ? 5 : 1);
        return index.toString().padLeft(width, '0');
      },
    );

    return out;
  }

  /// Exports a portable share bundle JSON containing game metadata, selected
  /// branch(es), snapshot(s), annotations, and optionally base64-encoded binary
  /// file blobs so the bundle can be imported on another machine.
  ///
  /// [scope] must be `'snapshot'`, `'branch'`, or `'game'`.
  Future<File> exportShareBundle({
    required String scope,
    required Game game,
    required GameRepository repository,
    required List<Snapshot> snapshots,
    required List<Branch> branches,
    required String destinationFilePath,
    bool includeBlobs = true,
  }) async {
    final objectStore = _layout.objectStoreFor(repository.gameReference);
    final blobs = <String, String>{};

    if (includeBlobs) {
      final hashes = <String>{};
      for (final s in snapshots) {
        for (final entry in s.fileTree) {
          hashes.add(entry.sha256Hash);
        }
      }
      for (final hash in hashes) {
        if (await objectStore.hasObject(hash)) {
          final bytes = await objectStore.readObjectBytes(hash);
          blobs[hash] = base64Encode(bytes);
        }
      }
    }

    final payload = {
      'format': 'file_stalker_share_bundle',
      'version': 1,
      'scope': scope,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'game': game.toMap(),
      'repository': repository.toMap(),
      'branches': branches.map((b) => b.toJson()).toList(),
      'snapshots': snapshots
          .map((s) => {
                'id': s.id,
                'repositoryId': s.repositoryId,
                'parentId': s.parentId,
                'timestamp': s.timestamp.toUtc().toIso8601String(),
                'branch': s.branch,
                'author': s.author,
                'message': s.message,
                'isOrigin': s.isOrigin,
                'fileTree': s.fileTree.map((e) => e.toJson()).toList(),
                'annotation': s.annotation?.toJson(),
              })
          .toList(),
      'blobs': blobs,
    };

    final file = File(destinationFilePath);
    await file.parent.create(recursive: true);
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(payload),
    );
    return file;
  }

  /// Parses and restores blobs from a previously exported share bundle JSON.
  Future<({
    String scope,
    Game game,
    List<Branch> branches,
    List<Snapshot> snapshots,
    int restoredBlobs,
  })> parseAndRestoreShareBundle({
    required String sourceFilePath,
    required GameRepository targetRepository,
  }) async {
    final content = await File(sourceFilePath).readAsString();
    final map = jsonDecode(content) as Map<String, dynamic>;
    final scope = (map['scope'] as String?) ?? 'game';
    final gameMap = Map<String, dynamic>.from(map['game'] as Map);
    final game = Game.fromMap(gameMap);

    final objectStore = _layout.objectStoreFor(targetRepository.gameReference);
    await objectStore.ensureInitialized();

    var restoredBlobs = 0;
    final rawBlobs = map['blobs'];
    if (rawBlobs is Map) {
      for (final entry in rawBlobs.entries) {
        final hash = entry.key.toString();
        final b64 = entry.value.toString();
        final objPath = objectStore.objectPathForHash(hash);
        final objFile = File(objPath);
        if (!await objFile.exists()) {
          await objFile.parent.create(recursive: true);
          await objFile.writeAsBytes(base64Decode(b64));
          restoredBlobs++;
        }
      }
    }

    final branches = ((map['branches'] as List?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .map((b) => Branch(
              repositoryId: targetRepository.id,
              name: b['name'] as String,
              headSnapshotId: b['headSnapshotId'] as String,
              targetDir: b['targetDir'] as String?,
              description: b['description'] as String?,
              createdAt: DateTime.parse(b['createdAt'] as String).toUtc(),
            ))
        .toList();

    final snapshots = ((map['snapshots'] as List?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .map((s) {
      final tree = ((s['fileTree'] as List?) ?? const [])
          .whereType<Map<String, dynamic>>()
          .map((e) => SnapshotFileEntry(
                relativeId: e['relativeId'] as String,
                originalPath: e['originalPath'] as String,
                fileName: e['fileName'] as String,
                sha256Hash: e['sha256Hash'] as String,
                fileSize: e['fileSize'] as int,
              ))
          .toList();

      SnapshotAnnotation? ann;
      if (s['annotation'] is Map<String, dynamic>) {
        final a = s['annotation'] as Map<String, dynamic>;
        ann = SnapshotAnnotation(
          id: a['id'] as String,
          snapshotId: a['snapshotId'] as String,
          description: a['description'] as String,
          author: a['author'] as String,
          operationType: OperationType.fromId(a['operationType'] as String),
          timestamp: DateTime.parse(a['timestamp'] as String).toUtc(),
          provenance: a['provenance'] as String?,
          additionalContext: a['additionalContext'] as Map<String, dynamic>?,
        );
      }

      return Snapshot(
        id: s['id'] as String,
        repositoryId: targetRepository.id,
        parentId: s['parentId'] as String?,
        timestamp: DateTime.parse(s['timestamp'] as String).toUtc(),
        branch: s['branch'] as String,
        author: s['author'] as String,
        message: s['message'] as String?,
        isOrigin: (s['isOrigin'] as bool?) ?? false,
        fileTree: tree,
        annotation: ann,
      );
    }).toList();

    return (
      scope: scope,
      game: game,
      branches: branches,
      snapshots: snapshots,
      restoredBlobs: restoredBlobs,
    );
  }
}
