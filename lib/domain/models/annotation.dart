import 'dart:convert';

enum OperationType {
  initial('initial', 'Repository Initialized'),
  normalSave('normal_save', 'Normal Game Save'),
  manualEdit('manual_edit', 'Manual Save Edit'),
  importedSave('imported_save', 'Imported Save'),
  restoredSave('restored_save', 'Restored Save'),
  experimental('experimental', 'Experimental Modification');

  final String id;
  final String displayName;

  const OperationType(this.id, this.displayName);

  static OperationType fromId(String id) {
    return OperationType.values.firstWhere(
      (e) => e.id == id,
      orElse: () => OperationType.normalSave,
    );
  }
}

/// Optional structured annotation attached to a snapshot.
class SnapshotAnnotation {
  final String id;
  final String snapshotId;
  final String description;
  final String author;
  final OperationType operationType;
  final DateTime timestamp;
  final String? provenance;
  final Map<String, dynamic>? additionalContext;

  const SnapshotAnnotation({
    required this.id,
    required this.snapshotId,
    required this.description,
    required this.author,
    required this.operationType,
    required this.timestamp,
    this.provenance,
    this.additionalContext,
  });

  SnapshotAnnotation copyWith({
    String? description,
    String? author,
    OperationType? operationType,
    DateTime? timestamp,
    String? provenance,
    bool clearProvenance = false,
    Map<String, dynamic>? additionalContext,
  }) =>
      SnapshotAnnotation(
        id: id,
        snapshotId: snapshotId,
        description: description ?? this.description,
        author: author ?? this.author,
        operationType: operationType ?? this.operationType,
        timestamp: timestamp ?? this.timestamp,
        provenance: clearProvenance ? null : (provenance ?? this.provenance),
        additionalContext: additionalContext ?? this.additionalContext,
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'snapshot_id': snapshotId,
        'description': description,
        'author': author,
        'operation_type': operationType.id,
        'timestamp': timestamp.toUtc().toIso8601String(),
        'provenance': provenance,
        'additional_context':
            additionalContext != null ? jsonEncode(additionalContext) : null,
      };

  Map<String, dynamic> toJson() => {
        'id': id,
        'snapshotId': snapshotId,
        'description': description,
        'author': author,
        'operationType': operationType.id,
        'timestamp': timestamp.toUtc().toIso8601String(),
        'provenance': provenance,
        'additionalContext': additionalContext,
      };

  factory SnapshotAnnotation.fromMap(Map<String, dynamic> map) =>
      SnapshotAnnotation(
        id: map['id'] as String,
        snapshotId: map['snapshot_id'] as String,
        description: map['description'] as String,
        author: map['author'] as String,
        operationType: OperationType.fromId(map['operation_type'] as String),
        timestamp: DateTime.parse(map['timestamp'] as String).toUtc(),
        provenance: map['provenance'] as String?,
        additionalContext: map['additional_context'] != null
            ? jsonDecode(map['additional_context'] as String)
                as Map<String, dynamic>
            : null,
      );
}
