import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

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
}
