enum TrackedFileStatus {
  clean('clean', 'Synced'),
  modified('modified', 'Modified'),
  newFile('new', 'New (Unsnapshotted)'),
  missing('missing', 'Missing'),
  locked('locked', 'Locked / In Use');

  final String id;
  final String displayName;

  const TrackedFileStatus(this.id, this.displayName);

  static TrackedFileStatus fromId(String id) {
    return TrackedFileStatus.values.firstWhere(
      (e) => e.id == id,
      orElse: () => TrackedFileStatus.clean,
    );
  }
}

/// Represents a file registered for version tracking in a game repository.
class TrackedFile {
  final String id;
  final String repositoryId;
  final String? branchName; // null = active/shared across repo
  final String originalPath;
  final String relativeId;
  final String fileName;
  final int fileSize;
  final String sha256Hash;
  final DateTime lastModified;
  final TrackedFileStatus status;

  const TrackedFile({
    required this.id,
    required this.repositoryId,
    this.branchName,
    required this.originalPath,
    required this.relativeId,
    required this.fileName,
    required this.fileSize,
    required this.sha256Hash,
    required this.lastModified,
    this.status = TrackedFileStatus.clean,
  });

  TrackedFile copyWith({
    String? id,
    String? repositoryId,
    String? branchName,
    bool clearBranchName = false,
    String? originalPath,
    String? relativeId,
    String? fileName,
    int? fileSize,
    String? sha256Hash,
    DateTime? lastModified,
    TrackedFileStatus? status,
  }) {
    return TrackedFile(
      id: id ?? this.id,
      repositoryId: repositoryId ?? this.repositoryId,
      branchName: clearBranchName ? null : (branchName ?? this.branchName),
      originalPath: originalPath ?? this.originalPath,
      relativeId: relativeId ?? this.relativeId,
      fileName: fileName ?? this.fileName,
      fileSize: fileSize ?? this.fileSize,
      sha256Hash: sha256Hash ?? this.sha256Hash,
      lastModified: lastModified ?? this.lastModified,
      status: status ?? this.status,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'repository_id': repositoryId,
        'branch_name': branchName,
        'original_path': originalPath,
        'relative_id': relativeId,
        'file_name': fileName,
        'file_size': fileSize,
        'sha256_hash': sha256Hash,
        'last_modified': lastModified.toUtc().toIso8601String(),
        'status': status.id,
      };

  factory TrackedFile.fromMap(Map<String, dynamic> map) => TrackedFile(
        id: map['id'] as String,
        repositoryId: map['repository_id'] as String,
        branchName: map['branch_name'] as String?,
        originalPath: map['original_path'] as String,
        relativeId: map['relative_id'] as String,
        fileName: map['file_name'] as String,
        fileSize: map['file_size'] as int,
        sha256Hash: map['sha256_hash'] as String,
        lastModified: DateTime.parse(map['last_modified'] as String).toUtc(),
        status: TrackedFileStatus.fromId(map['status'] as String),
      );
}
