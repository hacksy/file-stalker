import 'dart:convert';

import 'annotation.dart';

/// A single file entry inside a snapshot's immutable file tree.
class SnapshotFileEntry {
  final String relativeId;
  final String originalPath;
  final String fileName;
  final String sha256Hash;
  final int fileSize;

  const SnapshotFileEntry({
    required this.relativeId,
    required this.originalPath,
    required this.fileName,
    required this.sha256Hash,
    required this.fileSize,
  });

  Map<String, dynamic> toMap(String snapshotId) => {
        'snapshot_id': snapshotId,
        'relative_id': relativeId,
        'original_path': originalPath,
        'file_name': fileName,
        'sha256_hash': sha256Hash,
        'file_size': fileSize,
      };

  Map<String, dynamic> toJson() => {
        'relativeId': relativeId,
        'originalPath': originalPath,
        'fileName': fileName,
        'sha256Hash': sha256Hash,
        'fileSize': fileSize,
      };

  factory SnapshotFileEntry.fromMap(Map<String, dynamic> map) =>
      SnapshotFileEntry(
        relativeId: map['relative_id'] as String,
        originalPath: map['original_path'] as String,
        fileName: map['file_name'] as String,
        sha256Hash: map['sha256_hash'] as String,
        fileSize: map['file_size'] as int,
      );
}

/// An immutable point-in-time snapshot of all tracked files in a repository.
class Snapshot {
  final String id;
  final String repositoryId;
  final String? parentId;
  final DateTime timestamp;
  final String branch;
  final String author;
  final String? message;
  final bool isOrigin;
  final bool isPinned;
  final List<String> tags;
  final List<SnapshotFileEntry> fileTree;
  final SnapshotAnnotation? annotation;

  const Snapshot({
    required this.id,
    required this.repositoryId,
    required this.parentId,
    required this.timestamp,
    required this.branch,
    required this.author,
    this.message,
    this.isOrigin = false,
    this.isPinned = false,
    this.tags = const [],
    this.fileTree = const [],
    this.annotation,
  });

  Snapshot copyWith({
    String? parentId,
    bool clearParentId = false,
    String? message,
    bool clearMessage = false,
    bool? isPinned,
    List<String>? tags,
    List<SnapshotFileEntry>? fileTree,
    SnapshotAnnotation? annotation,
  }) {
    return Snapshot(
      id: id,
      repositoryId: repositoryId,
      parentId: clearParentId ? null : (parentId ?? this.parentId),
      timestamp: timestamp,
      branch: branch,
      author: author,
      message: clearMessage ? null : (message ?? this.message),
      isOrigin: isOrigin,
      isPinned: isPinned ?? this.isPinned,
      tags: tags ?? this.tags,
      fileTree: fileTree ?? this.fileTree,
      annotation: annotation ?? this.annotation,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'repository_id': repositoryId,
        'parent_id': parentId,
        'timestamp': timestamp.toUtc().toIso8601String(),
        'branch': branch,
        'author': author,
        'message': message,
        'is_origin': isOrigin ? 1 : 0,
        'is_pinned': isPinned ? 1 : 0,
        'tags': jsonEncode(tags),
      };

  factory Snapshot.fromMap(
    Map<String, dynamic> map, {
    List<SnapshotFileEntry> fileTree = const [],
    SnapshotAnnotation? annotation,
  }) {
    List<String> parsedTags = const [];
    final rawTags = map['tags'] as String?;
    if (rawTags != null && rawTags.isNotEmpty) {
      final decoded = jsonDecode(rawTags);
      if (decoded is List) {
        parsedTags = decoded.map((e) => e.toString()).toList();
      }
    }
    return Snapshot(
      id: map['id'] as String,
      repositoryId: map['repository_id'] as String,
      parentId: map['parent_id'] as String?,
      timestamp: DateTime.parse(map['timestamp'] as String).toUtc(),
      branch: map['branch'] as String,
      author: map['author'] as String,
      message: map['message'] as String?,
      isOrigin: (map['is_origin'] as int) == 1,
      isPinned: ((map['is_pinned'] as int?) ?? 0) == 1,
      tags: parsedTags,
      fileTree: fileTree,
      annotation: annotation,
    );
  }
}

enum DiffStatus {
  added,
  removed,
  modified,
  unchanged,
}

class FileDiffEntry {
  final String relativeId;
  final String fileName;
  final String originalPath;
  final DiffStatus status;
  final SnapshotFileEntry? before;
  final SnapshotFileEntry? after;

  const FileDiffEntry({
    required this.relativeId,
    required this.fileName,
    required this.originalPath,
    required this.status,
    this.before,
    this.after,
  });
}

class SnapshotDiff {
  final Snapshot base;
  final Snapshot target;
  final List<FileDiffEntry> entries;

  const SnapshotDiff({
    required this.base,
    required this.target,
    required this.entries,
  });

  List<FileDiffEntry> get added =>
      entries.where((e) => e.status == DiffStatus.added).toList();
  List<FileDiffEntry> get removed =>
      entries.where((e) => e.status == DiffStatus.removed).toList();
  List<FileDiffEntry> get modified =>
      entries.where((e) => e.status == DiffStatus.modified).toList();
  List<FileDiffEntry> get unchanged =>
      entries.where((e) => e.status == DiffStatus.unchanged).toList();
}
