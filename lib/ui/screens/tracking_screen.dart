import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../domain/models/annotation.dart';
import '../../domain/models/tracked_file.dart';
import '../../services/app_state.dart';
import '../theme/app_theme.dart';

class TrackingScreen extends StatelessWidget {
  final AppState appState;

  const TrackingScreen({super.key, required this.appState});

  Future<void> _addFiles(BuildContext context) async {
    final files = await FilePicker.pickFiles();
    if (files.isEmpty) return;
    final paths = files.map((f) => f.path).whereType<String>().toList();
    if (paths.isEmpty) return;

    try {
      await appState.addTrackedFiles(paths);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to track files: $e')),
        );
      }
    }
  }

  Future<void> _createManualSnapshot(BuildContext context) async {
    final msgController = TextEditingController();
    final descController = TextEditingController();
    var opType = OperationType.normalSave;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: const Text('Create Snapshot'),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: msgController,
                  decoration: const InputDecoration(
                    labelText: 'Snapshot Message',
                    hintText: 'e.g. Before Malenia boss fight',
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<OperationType>(
                  initialValue: opType,
                  decoration: const InputDecoration(
                    labelText: 'Operation Type (Annotation)',
                  ),
                  items: OperationType.values
                      .where((e) => e != OperationType.initial)
                      .map(
                        (e) => DropdownMenuItem(
                          value: e,
                          child: Text(e.displayName),
                        ),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => opType = v);
                  },
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: descController,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Annotation Notes (Optional)',
                    hintText: 'Additional context or provenance...',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Create Snapshot'),
            ),
          ],
        ),
      ),
    );

    if (confirmed == true) {
      await appState.createManualSnapshot(
        message: msgController.text,
        operationType: opType,
        annotationDescription: descController.text,
        provenance: 'Manual UI Snapshot',
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Snapshot created.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final game = appState.selectedGame;
    final repo = appState.selectedRepository;

    if (game == null || repo == null) {
      return const Center(
        child: Text('Select or add a game in the Library to track files.'),
      );
    }

    final files = appState.trackedFiles;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
          child: Row(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'File Tracking — ${game.name}',
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Branch: ${repo.currentBranch} • ${appState.hasPendingChanges ? "Pending changes detected" : "Working files match latest snapshot"}',
                    style: TextStyle(
                      fontSize: 12,
                      color: appState.hasPendingChanges
                          ? AppTheme.statusPending
                          : AppTheme.statusClean,
                    ),
                  ),
                ],
              ),
              const Spacer(),
              OutlinedButton.icon(
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('Refresh'),
                onPressed: appState.refreshTracking,
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Track Files'),
                onPressed: () => _addFiles(context),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                icon: const Icon(Icons.camera_alt_outlined, size: 18),
                label: const Text('Create Snapshot'),
                onPressed: () => _createManualSnapshot(context),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: files.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.folder_open,
                        size: 52,
                        color: Colors.grey.shade600,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'No files are currently tracked for ${game.name}.',
                        style: TextStyle(color: Colors.grey.shade400),
                      ),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        icon: const Icon(Icons.add),
                        label: const Text('Select Save Files to Track'),
                        onPressed: () => _addFiles(context),
                      ),
                    ],
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: files.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final f = files[index];
                    final statusColor = switch (f.status) {
                      TrackedFileStatus.clean => AppTheme.statusClean,
                      TrackedFileStatus.modified => AppTheme.statusPending,
                      TrackedFileStatus.newFile => AppTheme.accentSecondary,
                      TrackedFileStatus.missing => AppTheme.statusError,
                      TrackedFileStatus.locked => AppTheme.statusError,
                    };

                    return Card(
                      child: ListTile(
                        leading: Icon(
                          Icons.insert_drive_file_outlined,
                          color: statusColor,
                        ),
                        title: Row(
                          children: [
                            Text(
                              f.fileName,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: statusColor.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(color: statusColor),
                              ),
                              child: Text(
                                f.status.displayName,
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                  color: statusColor,
                                ),
                              ),
                            ),
                          ],
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const SizedBox(height: 2),
                            Text(
                              f.originalPath,
                              style: TextStyle(
                                fontSize: 11,
                                color: Colors.grey.shade400,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'SHA-256: ${f.sha256Hash.substring(0, 16)}... • ${_formatBytes(f.fileSize)} • Modified: ${DateFormat.yMd().add_Hms().format(f.lastModified.toLocal())}',
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 11,
                                color: Colors.grey.shade500,
                              ),
                            ),
                          ],
                        ),
                        trailing: IconButton(
                          icon: const Icon(Icons.close, size: 18),
                          tooltip: 'Stop Tracking File',
                          onPressed: () => appState.removeTrackedFile(f.id),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }
}
