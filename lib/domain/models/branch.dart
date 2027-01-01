/// A named branch pointer referencing its latest snapshot.
class Branch {
  final String repositoryId;
  final String name;
  final String headSnapshotId;
  final DateTime createdAt;

  const Branch({
    required this.repositoryId,
    required this.name,
    required this.headSnapshotId,
    required this.createdAt,
  });

  Branch copyWith({
    String? headSnapshotId,
  }) =>
      Branch(
        repositoryId: repositoryId,
        name: name,
        headSnapshotId: headSnapshotId ?? this.headSnapshotId,
        createdAt: createdAt,
      );

  Map<String, dynamic> toMap() => {
        'repository_id': repositoryId,
        'name': name,
        'head_snapshot_id': headSnapshotId,
        'created_at': createdAt.toUtc().toIso8601String(),
      };

  factory Branch.fromMap(Map<String, dynamic> map) => Branch(
        repositoryId: map['repository_id'] as String,
        name: map['name'] as String,
        headSnapshotId: map['head_snapshot_id'] as String,
        createdAt: DateTime.parse(map['created_at'] as String).toUtc(),
      );
}
