/// Represents a game's independent version-control repository.
class GameRepository {
  final String id;
  final String gameId;
  final String gameReference;
  final String originSnapshotId;
  final String currentBranch;
  final DateTime createdAt;

  const GameRepository({
    required this.id,
    required this.gameId,
    required this.gameReference,
    required this.originSnapshotId,
    required this.currentBranch,
    required this.createdAt,
  });

  GameRepository copyWith({
    String? id,
    String? gameId,
    String? gameReference,
    String? originSnapshotId,
    String? currentBranch,
    DateTime? createdAt,
  }) {
    return GameRepository(
      id: id ?? this.id,
      gameId: gameId ?? this.gameId,
      gameReference: gameReference ?? this.gameReference,
      originSnapshotId: originSnapshotId ?? this.originSnapshotId,
      currentBranch: currentBranch ?? this.currentBranch,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'game_id': gameId,
        'game_reference': gameReference,
        'origin_snapshot_id': originSnapshotId,
        'current_branch': currentBranch,
        'created_at': createdAt.toUtc().toIso8601String(),
      };

  factory GameRepository.fromMap(Map<String, dynamic> map) => GameRepository(
        id: map['id'] as String,
        gameId: map['game_id'] as String,
        gameReference: map['game_reference'] as String,
        originSnapshotId: map['origin_snapshot_id'] as String,
        currentBranch: map['current_branch'] as String,
        createdAt: DateTime.parse(map['created_at'] as String).toUtc(),
      );
}
