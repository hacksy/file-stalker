import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../domain/models/annotation.dart';
import '../domain/models/branch.dart';
import '../domain/models/game.dart';
import '../domain/models/repository.dart';
import 'object_store.dart';

/// Manages the on-disk directory layout for application data and
/// per-game repositories:
///
/// ```
/// application-data/
///   database.sqlite
///   artwork/
///   repositories/
///     <game-reference>/
///       repository.json
///       objects/
///         ab/abcdef...
///       refs/
///         heads/
///           main
///       metadata/
///         annotations/
/// ```
class RepositoryLayout {
  final Directory rootDir;

  RepositoryLayout(this.rootDir);

  String get databasePath => p.join(rootDir.path, 'database.sqlite');
  Directory get artworkDir => Directory(p.join(rootDir.path, 'artwork'));
  Directory get viewersDir => Directory(p.join(rootDir.path, 'viewers'));
  Directory get profilesDir => Directory(p.join(rootDir.path, 'profiles'));
  Directory get repositoriesDir =>
      Directory(p.join(rootDir.path, 'repositories'));

  Directory repoDir(String gameReference) =>
      Directory(p.join(repositoriesDir.path, gameReference));

  Directory objectsDir(String gameReference) =>
      Directory(p.join(repoDir(gameReference).path, 'objects'));

  Directory refsHeadsDir(String gameReference) =>
      Directory(p.join(repoDir(gameReference).path, 'refs', 'heads'));

  Directory annotationsDir(String gameReference) =>
      Directory(p.join(repoDir(gameReference).path, 'metadata', 'annotations'));

  ObjectStore objectStoreFor(String gameReference) =>
      ObjectStore(objectsDir(gameReference));

  Future<void> ensureRootDirectories() async {
    await rootDir.create(recursive: true);
    await artworkDir.create(recursive: true);
    await viewersDir.create(recursive: true);
    await profilesDir.create(recursive: true);
    await repositoriesDir.create(recursive: true);
  }

  Future<void> initializeRepositoryDirectories(String gameReference) async {
    await ensureRootDirectories();
    await repoDir(gameReference).create(recursive: true);
    await objectsDir(gameReference).create(recursive: true);
    await refsHeadsDir(gameReference).create(recursive: true);
    await annotationsDir(gameReference).create(recursive: true);
  }

  Future<void> writeRepositoryManifest(
    GameRepository repo,
    Game game,
  ) async {
    final file = File(p.join(repoDir(repo.gameReference).path, 'repository.json'));
    final data = {
      'repository': repo.toMap(),
      'game': {
        'id': game.id,
        'name': game.name,
        'provider': game.provider.id,
        'providerId': game.providerId,
        'platform': game.platform.id,
      },
    };
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(data),
    );
  }

  Future<void> writeBranchRef(String gameReference, Branch branch) async {
    final safeName = branch.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final file = File(p.join(refsHeadsDir(gameReference).path, safeName));
    await file.parent.create(recursive: true);
    await file.writeAsString('${branch.headSnapshotId}\n');
    final metaFile =
        File(p.join(refsHeadsDir(gameReference).path, '$safeName.meta.json'));
    await metaFile.writeAsString(
      const JsonEncoder.withIndent('  ').convert(branch.toJson()),
    );
  }

  Future<void> writeAnnotationFile(
    String gameReference,
    SnapshotAnnotation annotation,
  ) async {
    final file = File(
      p.join(annotationsDir(gameReference).path, '${annotation.id}.json'),
    );
    await file.parent.create(recursive: true);
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(annotation.toJson()),
    );
  }

  Future<void> deleteAnnotationFile(
    String gameReference,
    String annotationId,
  ) async {
    final file = File(
      p.join(annotationsDir(gameReference).path, '$annotationId.json'),
    );
    if (await file.exists()) {
      await file.delete();
    }
  }
}
