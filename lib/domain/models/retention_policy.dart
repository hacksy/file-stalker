/// Optional retention / auto-prune policy for thinning older automatic
/// snapshots while always preserving manual, pinned, origin, and branch HEAD
/// snapshots. **Off by default.**
class RetentionPolicy {
  final bool enabled;
  final int keepLastAutoSnapshots;
  final int thinAfterDays; // keep 1 auto-snapshot per day after this many days

  const RetentionPolicy({
    this.enabled = false,
    this.keepLastAutoSnapshots = 20,
    this.thinAfterDays = 7,
  });

  RetentionPolicy copyWith({
    bool? enabled,
    int? keepLastAutoSnapshots,
    int? thinAfterDays,
  }) =>
      RetentionPolicy(
        enabled: enabled ?? this.enabled,
        keepLastAutoSnapshots:
            keepLastAutoSnapshots ?? this.keepLastAutoSnapshots,
        thinAfterDays: thinAfterDays ?? this.thinAfterDays,
      );
}

/// Deduplicated vs. logical disk usage summary for a game repository.
class StorageStats {
  final String repositoryId;
  final int totalSnapshots;
  final int pinnedSnapshots;
  final int totalLogicalBytes; // sum of file sizes across all snapshots
  final int uniqueObjectCount;
  final int storedObjectCount;
  final int deduplicatedBytes; // actual unique blob bytes on disk
  final int unreferencedObjectCount;

  const StorageStats({
    required this.repositoryId,
    required this.totalSnapshots,
    required this.pinnedSnapshots,
    required this.totalLogicalBytes,
    required this.uniqueObjectCount,
    required this.storedObjectCount,
    required this.deduplicatedBytes,
    required this.unreferencedObjectCount,
  });

  double get savingsPercent => totalLogicalBytes <= 0
      ? 0
      : ((totalLogicalBytes - deduplicatedBytes) / totalLogicalBytes * 100)
          .clamp(0, 100);
}
