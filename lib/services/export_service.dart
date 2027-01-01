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
  /// Returns the number of exported files.
  Future<int> exportSnapshotFiles({
    required GameRepository repository,
    required Snapshot snapshot,
    required String destinationDirPath,
  }) async {
    final destDir = Directory(destinationDirPath);
    await destDir.create(recursive: true);
    final objectStore = _layout.objectStoreFor(repository.gameReference);

    var count = 0;
    for (final entry in snapshot.fileTree) {
      final outPath = p.join(destDir.path, entry.fileName);
      await objectStore.restoreObjectToPath(entry.sha256Hash, outPath);
      count++;
    }
    return count;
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
