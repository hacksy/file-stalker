import 'dart:convert';

/// Types of automatic snapshot trigger rules.
///
/// Designed so additional rule types (e.g., process-exit, file-count threshold,
/// schedule, size delta) can be added without changing persistence schema.
enum TriggerRuleType {
  minInterval('min_interval', 'Minimum Interval'),
  debounce('debounce', 'Debounce Delay');

  final String id;
  final String displayName;

  const TriggerRuleType(this.id, this.displayName);

  static TriggerRuleType fromId(String id) {
    return TriggerRuleType.values.firstWhere(
      (e) => e.id == id,
      orElse: () => TriggerRuleType.minInterval,
    );
  }
}

/// Configurable rule governing when automatic snapshots are allowed to run.
class TriggerRule {
  static const int defaultIntervalSeconds = 10;

  final String id;
  final String? repositoryId; // null = global default rule
  final TriggerRuleType type;
  final bool enabled;
  final Map<String, dynamic> config;
  final DateTime updatedAt;

  const TriggerRule({
    required this.id,
    this.repositoryId,
    required this.type,
    this.enabled = true,
    this.config = const {'seconds': defaultIntervalSeconds},
    required this.updatedAt,
  });

  factory TriggerRule.defaultMinInterval({
    String id = 'global_min_interval',
    String? repositoryId,
    int seconds = defaultIntervalSeconds,
    bool enabled = true,
  }) {
    return TriggerRule(
      id: id,
      repositoryId: repositoryId,
      type: TriggerRuleType.minInterval,
      enabled: enabled,
      config: {'seconds': seconds},
      updatedAt: DateTime.now().toUtc(),
    );
  }

  int get seconds {
    final val = config['seconds'];
    if (val is int) return val;
    if (val is num) return val.toInt();
    return defaultIntervalSeconds;
  }

  Duration get duration => Duration(seconds: seconds < 0 ? 0 : seconds);

  TriggerRule copyWith({
    String? id,
    String? repositoryId,
    TriggerRuleType? type,
    bool? enabled,
    Map<String, dynamic>? config,
    DateTime? updatedAt,
  }) {
    return TriggerRule(
      id: id ?? this.id,
      repositoryId: repositoryId ?? this.repositoryId,
      type: type ?? this.type,
      enabled: enabled ?? this.enabled,
      config: config ?? this.config,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  /// Evaluates whether this rule permits an automatic snapshot right now.
  ///
  /// For [TriggerRuleType.minInterval], returns `true` if no previous snapshot
  /// timestamp exists or if at least [duration] has elapsed since
  /// [lastSnapshotAt].
  bool allowsSnapshot({
    required DateTime? lastSnapshotAt,
    required DateTime now,
  }) {
    if (!enabled) return true;
    if (type == TriggerRuleType.minInterval) {
      if (lastSnapshotAt == null) return true;
      return now.difference(lastSnapshotAt) >= duration;
    }
    return true;
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'repository_id': repositoryId,
        'type': type.id,
        'enabled': enabled ? 1 : 0,
        'config': jsonEncode(config),
        'updated_at': updatedAt.toUtc().toIso8601String(),
      };

  Map<String, dynamic> toJson() => {
        'id': id,
        'repositoryId': repositoryId,
        'type': type.id,
        'enabled': enabled,
        'config': config,
        'updatedAt': updatedAt.toUtc().toIso8601String(),
      };

  factory TriggerRule.fromMap(Map<String, dynamic> map) {
    Map<String, dynamic> decodedConfig = const {};
    final raw = map['config'] as String?;
    if (raw != null && raw.isNotEmpty) {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        decodedConfig = decoded;
      }
    }
    return TriggerRule(
      id: map['id'] as String,
      repositoryId: map['repository_id'] as String?,
      type: TriggerRuleType.fromId(map['type'] as String),
      enabled: (map['enabled'] as int) == 1,
      config: decodedConfig,
      updatedAt: DateTime.parse(map['updated_at'] as String).toUtc(),
    );
  }
}
