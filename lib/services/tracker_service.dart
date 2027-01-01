import 'dart:async';

/// Event emitted by any [TrackerService] implementation when tracked state
/// changes or an automatic snapshot is created.
class TrackerEvent {
  final String repositoryId;
  final String? message;
  final bool snapshotCreated;

  const TrackerEvent({
    required this.repositoryId,
    this.message,
    this.snapshotCreated = false,
  });
}

/// Abstract tracking backend shared by [FileTrackerService] (disk files and
/// recursive folders) and [RegeditTrackerService] (Windows Registry keys).
abstract class TrackerService {
  String get trackerId;

  Stream<TrackerEvent> get events;

  bool isRepositoryPaused(String repositoryId);

  void setRepositoryPaused(String repositoryId, bool paused);

  Future<void> startAll();

  Future<void> syncWatchesForRepository(String repositoryId);

  Future<bool> refreshRepository(String repositoryId);

  /// Writes captured snapshot [bytes] back to the real target
  /// (e.g. disk file path or live Windows Registry key via `reg import`).
  Future<void> restoreBytes(String targetPath, List<int> bytes);

  Future<void> dispose();
}
