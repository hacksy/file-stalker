import 'dart:convert';

/// Represents a user-configured tracking target (a single file or a recursive
/// directory tree) along with optional exclusion patterns.
///
/// When [autoSnapshot] is `true` (default), changes to this target trigger a
/// new automatic snapshot. When `false`, the target is still tracked and
/// included in snapshots created by other triggers or manually, but changes to
/// it alone do NOT create a new snapshot.
class TrackingTarget {
  final String id;
  final String repositoryId;
  final String? branchName; // null = active/shared across repo
  final String path;
  final bool isDirectory;
  final bool autoSnapshot;
  final List<String> excludePatterns;
  final DateTime createdAt;
  final DateTime updatedAt;

  const TrackingTarget({
    required this.id,
    required this.repositoryId,
    this.branchName,
    required this.path,
    required this.isDirectory,
    this.autoSnapshot = true,
    this.excludePatterns = const [],
    required this.createdAt,
    required this.updatedAt,
  });

  TrackingTarget copyWith({
    String? id,
    String? repositoryId,
    String? branchName,
    bool clearBranchName = false,
    String? path,
    bool? isDirectory,
    bool? autoSnapshot,
    List<String>? excludePatterns,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return TrackingTarget(
      id: id ?? this.id,
      repositoryId: repositoryId ?? this.repositoryId,
      branchName: clearBranchName ? null : (branchName ?? this.branchName),
      path: path ?? this.path,
      isDirectory: isDirectory ?? this.isDirectory,
      autoSnapshot: autoSnapshot ?? this.autoSnapshot,
      excludePatterns: excludePatterns ?? this.excludePatterns,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'repository_id': repositoryId,
        'branch_name': branchName,
        'path': path,
        'is_directory': isDirectory ? 1 : 0,
        'auto_snapshot': autoSnapshot ? 1 : 0,
        'exclude_patterns': jsonEncode(excludePatterns),
        'created_at': createdAt.toUtc().toIso8601String(),
        'updated_at': updatedAt.toUtc().toIso8601String(),
      };

  Map<String, dynamic> toJson() => {
        'id': id,
        'repositoryId': repositoryId,
        'branchName': branchName,
        'path': path,
        'isDirectory': isDirectory,
        'autoSnapshot': autoSnapshot,
        'excludePatterns': excludePatterns,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'updatedAt': updatedAt.toUtc().toIso8601String(),
      };

  factory TrackingTarget.fromMap(Map<String, dynamic> map) {
    final rawPatterns = map['exclude_patterns'] as String?;
    List<String> patterns = const [];
    if (rawPatterns != null && rawPatterns.isNotEmpty) {
      final decoded = jsonDecode(rawPatterns);
      if (decoded is List) {
        patterns = decoded.map((e) => e.toString()).toList();
      }
    }
    return TrackingTarget(
      id: map['id'] as String,
      repositoryId: map['repository_id'] as String,
      branchName: map['branch_name'] as String?,
      path: map['path'] as String,
      isDirectory: (map['is_directory'] as int) == 1,
      autoSnapshot: ((map['auto_snapshot'] as int?) ?? 1) == 1,
      excludePatterns: patterns,
      createdAt: DateTime.parse(map['created_at'] as String).toUtc(),
      updatedAt: DateTime.parse(map['updated_at'] as String).toUtc(),
    );
  }
}
