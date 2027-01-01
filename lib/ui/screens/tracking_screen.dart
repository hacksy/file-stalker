import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../domain/models/annotation.dart';
import '../../domain/models/tracked_file.dart';
import '../../domain/models/tracking_target.dart';
import '../../services/app_state.dart';
import '../../services/directory_picker_helper.dart';
import '../../services/windows_registry_tracker.dart';
import '../theme/app_theme.dart';

class TrackingScreen extends StatefulWidget {
  final AppState appState;

  const TrackingScreen({super.key, required this.appState});

  @override
  State<TrackingScreen> createState() => _TrackingScreenState();
}

class _TrackingScreenState extends State<TrackingScreen> {
  String _search = '';

  AppState get appState => widget.appState;

  Future<void> _addFiles() async {
    final files = await FilePicker.pickFiles();
    if (files.isEmpty) return;
    final paths = files.map((f) => f.path).whereType<String>().toList();
    if (paths.isEmpty) return;

    try {
      for (final path in paths) {
        await appState.addTrackingTarget(path: path, isDirectory: false);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to track files: $e')),
        );
      }
    }
  }

  Future<void> _addRegistryKey() async {
    final keyCtrl = TextEditingController();
    String? selectedBranch;
    final branchNames = appState.branches.map((b) => b.name).toList();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Track Windows Registry Key (Windows Only)'),
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: keyCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Registry Key Path *',
                    hintText: r'HKCU\Software\Team Cherry\Hollow Knight',
                    helperText:
                        'Exports key recursively to deterministic JSON for snapshotting & diffing',
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String?>(
                  initialValue: selectedBranch,
                  decoration: const InputDecoration(labelText: 'Target Branch'),
                  items: [
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text('Shared / Active Branch'),
                    ),
                    ...branchNames.map(
                      (b) => DropdownMenuItem<String?>(
                        value: b,
                        child: Text(b),
                      ),
                    ),
                  ],
                  onChanged: (v) => setDialogState(() => selectedBranch = v),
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
              child: const Text('Export & Track Key'),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true || keyCtrl.text.trim().isEmpty) return;
    final repo = appState.selectedRepository;
    if (repo == null) return;

    try {
      final regDir = Directory(
        '${appState.layout.repoDir(repo.gameReference).path}/registry',
      );
      final regFile = await WindowsRegistryTracker.exportKeyToFile(
        keyPath: keyCtrl.text.trim(),
        outputDir: regDir,
      );
      appState.registryWatcher.registerKey(
        repositoryId: repo.id,
        keyPath: keyCtrl.text.trim(),
        outputDir: regDir,
      );
      await appState.addTrackingTarget(
        path: regFile.path,
        branchName: selectedBranch,
        isDirectory: false,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Tracking registry key: ${keyCtrl.text.trim()}')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Registry tracking failed: $e')),
        );
      }
    }
  }

  Future<void> _addFolder() async {
    final dirPath = await pickDirectoryPath();
    if (dirPath == null || dirPath.isEmpty) return;
    if (!mounted) return;
    await _openTargetEditor(initialPath: dirPath, initialIsDir: true);
  }

  Future<void> _openTargetEditor({
    TrackingTarget? existing,
    String? initialPath,
    bool initialIsDir = true,
  }) async {
    final pathCtrl = TextEditingController(
      text: existing?.path ?? initialPath ?? '',
    );
    final excludesCtrl = TextEditingController(
      text: (existing?.excludePatterns ?? const []).join(', '),
    );
    var isDir = existing?.isDirectory ?? initialIsDir;
    String? selectedBranch = existing?.branchName;
    final branchNames = appState.branches.map((b) => b.name).toList();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(
            existing == null
                ? 'Add Tracking Target'
                : 'Edit Tracking Configuration',
          ),
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: pathCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Target File or Folder Path *',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: () async {
                        if (isDir) {
                          final d = await pickDirectoryPath();
                          if (d != null) pathCtrl.text = d;
                        } else {
                          final f = await FilePicker.pickFiles();
                          if (f.isNotEmpty && f.first.path != null) {
                            pathCtrl.text = f.first.path!;
                          }
                        }
                      },
                      child: const Text('Browse'),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Track folder recursively'),
                  subtitle: const Text(
                    'Include all nested subdirectories and files',
                  ),
                  value: isDir,
                  onChanged: (v) => setDialogState(() => isDir = v),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String?>(
                  initialValue: selectedBranch != null &&
                          branchNames.contains(selectedBranch)
                      ? selectedBranch
                      : null,
                  decoration: const InputDecoration(
                    labelText: 'Target Branch',
                    helperText:
                        'Assign different files to different branches (e.g. save → main, config → config)',
                  ),
                  items: [
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text('Shared / Active Branch'),
                    ),
                    ...branchNames.map(
                      (b) => DropdownMenuItem<String?>(
                        value: b,
                        child: Text(b),
                      ),
                    ),
                  ],
                  onChanged: (v) => setDialogState(() => selectedBranch = v),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: excludesCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Exclusion Rules (comma-separated)',
                    hintText: '*.tmp, *.bak, cache/, logs/',
                    helperText:
                        'Supports globs, extensions, relative paths, or folder names',
                  ),
                ),
                if (isDir) ...[
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.preview_outlined, size: 16),
                      label: const Text('Dry-Run Preview Rules'),
                      onPressed: () async {
                        final patterns = excludesCtrl.text
                            .split(',')
                            .map((e) => e.trim())
                            .where((e) => e.isNotEmpty)
                            .toList();
                        final dry = await appState.dryRunTrackingRules(
                          directoryPath: pathCtrl.text.trim(),
                          excludePatterns: patterns,
                        );
                        if (!ctx.mounted) return;
                        await showDialog<void>(
                          context: ctx,
                          builder: (dCtx) => AlertDialog(
                            title: Text(
                              'Dry-Run: ${dry.included.length} tracked, ${dry.excluded.length} excluded',
                            ),
                            content: SizedBox(
                              width: 440,
                              height: 300,
                              child: ListView(
                                children: [
                                  const Text(
                                    'Included:',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                      color: AppTheme.statusClean,
                                    ),
                                  ),
                                  for (final f in dry.included.take(40))
                                    Text('+ $f', style: const TextStyle(fontSize: 11)),
                                  const SizedBox(height: 10),
                                  const Text(
                                    'Excluded:',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                      color: AppTheme.statusError,
                                    ),
                                  ),
                                  for (final f in dry.excluded.take(40))
                                    Text('- $f', style: const TextStyle(fontSize: 11)),
                                ],
                              ),
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(dCtx),
                                child: const Text('Close'),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ],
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
              child: Text(existing == null ? 'Add Target' : 'Save & Rescan'),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true || pathCtrl.text.trim().isEmpty) return;

    final patterns = excludesCtrl.text
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    try {
      if (existing == null) {
        await appState.addTrackingTarget(
          path: pathCtrl.text.trim(),
          branchName: selectedBranch,
          isDirectory: isDir,
          excludePatterns: patterns,
        );
      } else {
        await appState.updateTrackingTarget(
          targetId: existing.id,
          branchName: selectedBranch,
          clearBranchName: selectedBranch == null,
          path: pathCtrl.text.trim(),
          isDirectory: isDir,
          excludePatterns: patterns,
        );
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              existing == null
                  ? 'Tracking target added and scanned.'
                  : 'Tracking configuration updated and re-indexed.',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to update tracking target: $e')),
        );
      }
    }
  }

  Future<void> _createManualSnapshot() async {
    final msgController = TextEditingController();
    final descController = TextEditingController();
    var opType = OperationType.normalSave;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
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
                    if (v != null) setDialogState(() => opType = v);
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
      if (mounted) {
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

    final targets = appState.trackingTargets;
    final files = appState.trackedFiles.where((f) {
      if (_search.isEmpty) return true;
      final q = _search.toLowerCase();
      return f.fileName.toLowerCase().contains(q) ||
          f.originalPath.toLowerCase().contains(q);
    }).toList();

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
                icon: Icon(
                  appState.isSelectedGamePaused
                      ? Icons.play_arrow
                      : Icons.pause,
                  size: 18,
                  color: appState.isSelectedGamePaused
                      ? AppTheme.statusPending
                      : null,
                ),
                label: Text(
                  appState.isSelectedGamePaused ? 'Resume Auto' : 'Pause Auto',
                ),
                onPressed: appState.togglePauseSelectedGame,
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('Refresh'),
                onPressed: appState.refreshTracking,
              ),
              const SizedBox(width: 8),
              PopupMenuButton<String>(
                tooltip: 'Advanced Tracking Options',
                icon: const Icon(Icons.tune, size: 18),
                onSelected: (v) {
                  if (v == 'regedit') _addRegistryKey();
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'regedit',
                    enabled: WindowsRegistryTracker.isSupported,
                    child: Text(
                      WindowsRegistryTracker.isSupported
                          ? 'Track Windows Registry Key...'
                          : 'Track Windows Registry Key (Windows only)',
                    ),
                  ),
                ],
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.create_new_folder_outlined, size: 18),
                label: const Text('Track Folder'),
                onPressed: _addFolder,
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Track Files'),
                onPressed: _addFiles,
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                icon: const Icon(Icons.camera_alt_outlined, size: 18),
                label: const Text('Create Snapshot'),
                onPressed: _createManualSnapshot,
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (targets.isNotEmpty) ...[
                Text(
                  'Tracking Rules & Targets (${targets.length})',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textSecondary,
                  ),
                ),
                const SizedBox(height: 8),
                for (final t in targets) ...[
                  Card(
                    child: ListTile(
                      leading: Icon(
                        t.isDirectory
                            ? Icons.folder_outlined
                            : Icons.description_outlined,
                        color: AppTheme.accentPrimary,
                      ),
                      title: Text(
                        t.path,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        '${t.isDirectory ? "Recursive Folder" : "Single File"} • '
                        'Branch: ${t.branchName ?? "Shared / Active"} • '
                        'Excludes: ${t.excludePatterns.isEmpty ? "None" : t.excludePatterns.join(", ")}',
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.edit_outlined, size: 18),
                            tooltip: 'Edit Target & Exclusions',
                            onPressed: () => _openTargetEditor(existing: t),
                          ),
                          IconButton(
                            icon: const Icon(
                              Icons.delete_outline,
                              size: 18,
                              color: AppTheme.statusError,
                            ),
                            tooltip: 'Remove Target',
                            onPressed: () =>
                                appState.removeTrackingTarget(t.id),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                ],
                const SizedBox(height: 14),
              ],
              Row(
                children: [
                  Text(
                    'Indexed Tracked Files (${files.length})',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  const Spacer(),
                  SizedBox(
                    width: 240,
                    child: TextField(
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search, size: 16),
                        hintText: 'Filter tracked files...',
                      ),
                      onChanged: (v) => setState(() => _search = v),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (files.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 40),
                  child: Center(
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
                          icon: const Icon(Icons.create_new_folder_outlined),
                          label: const Text('Track Folder or Files'),
                          onPressed: _addFolder,
                        ),
                      ],
                    ),
                  ),
                )
              else
                for (final f in files) ...[
                  _buildFileCard(f),
                  const SizedBox(height: 8),
                ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildFileCard(TrackedFile f) {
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
            Flexible(
              child: Text(
                f.fileName,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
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
              style: TextStyle(fontSize: 11, color: Colors.grey.shade400),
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
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }
}
