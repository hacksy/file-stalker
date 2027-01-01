/// A named branch pointer referencing its latest snapshot and an optional
/// mapped directory (for tracking divergent installs, mods, save slots, or
/// ROM sets that share the same game).
class Branch {
  final String repositoryId;
  final String name;
  final String headSnapshotId;
  final String? targetDir;
  final String? description;
  final DateTime createdAt;

  const Branch({
    required this.repositoryId,
    required this.name,
    required this.headSnapshotId,
    this.targetDir,
    this.description,
    required this.createdAt,
  });

  Branch copyWith({
    String? headSnapshotId,
    String? targetDir,
    bool clearTargetDir = false,
    String? description,
    bool clearDescription = false,
  }) =>
      Branch(
        repositoryId: repositoryId,
        name: name,
        headSnapshotId: headSnapshotId ?? this.headSnapshotId,
        targetDir: clearTargetDir ? null : (targetDir ?? this.targetDir),
        description:
            clearDescription ? null : (description ?? this.description),
        createdAt: createdAt,
      );

  Map<String, dynamic> toMap() => {
        'repository_id': repositoryId,
        'name': name,
        'head_snapshot_id': headSnapshotId,
        'target_dir': targetDir,
        'description': description,
        'created_at': createdAt.toUtc().toIso8601String(),
      };

  Map<String, dynamic> toJson() => {
        'repositoryId': repositoryId,
        'name': name,
        'headSnapshotId': headSnapshotId,
        'targetDir': targetDir,
        'description': description,
        'createdAt': createdAt.toUtc().toIso8601String(),
      };

  factory Branch.fromMap(Map<String, dynamic> map) => Branch(
        repositoryId: map['repository_id'] as String,
        name: map['name'] as String,
        headSnapshotId: map['head_snapshot_id'] as String,
        targetDir: map['target_dir'] as String?,
        description: map['description'] as String?,
        createdAt: DateTime.parse(map['created_at'] as String).toUtc(),
      );
}
