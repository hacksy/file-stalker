import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../domain/exceptions/vault_exceptions.dart';
import '../../domain/models/annotation.dart';
import '../../domain/models/lua_viewer.dart';
import '../../domain/models/snapshot.dart';
import '../../services/app_state.dart';
import '../../services/directory_picker_helper.dart';
import '../theme/app_theme.dart';
import '../widgets/preview_widget_renderer.dart';

class SnapshotDetailsPanel extends StatelessWidget {
  final AppState appState;
  final Snapshot snapshot;
  final Snapshot? compareAgainst;

  const SnapshotDetailsPanel({
    super.key,
    required this.appState,
    required this.snapshot,
    this.compareAgainst,
  });

  Future<void> _handleRestore(BuildContext context) async {
    final repo = appState.selectedRepository;
    final activeBranch = repo != null
        ? appState.branches
            .where((b) => b.name == repo.currentBranch)
            .firstOrNull
        : null;
    final isHead = activeBranch?.headSnapshotId == snapshot.id;

    String? newBranchName;
    bool createBranch = false;

    if (!isHead) {
      final existingAtSnap = appState.branches
          .where((b) => b.headSnapshotId == snapshot.id)
          .firstOrNull;
      final branchCtrl = TextEditingController(
        text: existingAtSnap?.name ?? 'restore-${snapshot.id.substring(0, 8)}',
      );
      createBranch = false; // Default OFF to prevent accidental duplicate branches
      final proceed = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: Text('Restore ${snapshot.id.substring(0, 8)}'),
            content: SizedBox(
              width: 440,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    existingAtSnap != null
                        ? 'Branch "${existingAtSnap.name}" already sits on this snapshot. Restoring will not create a duplicate branch.'
                        : 'Restoring adds a new restore snapshot on "${repo?.currentBranch ?? "main"}" without losing history.',
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Fork a new branch instead'),
                    subtitle: const Text(
                      'Only enable if you want a separate parallel branch from this point',
                    ),
                    value: createBranch,
                    onChanged: (v) => setDialogState(() => createBranch = v),
                  ),
                  if (createBranch) ...[
                    const SizedBox(height: 8),
                    TextField(
                      controller: branchCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Branch Name',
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
                child: const Text('Restore'),
              ),
            ],
          ),
        ),
      );
      if (proceed != true) return;
      newBranchName = branchCtrl.text.trim();
    }

    try {
      await appState.restoreSnapshot(
        snapshot.id,
        confirmOverwrite: false,
        createBranchIfNotHead: createBranch,
        newBranchName: createBranch ? newBranchName : null,
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Restored to ${snapshot.id.substring(0, 8)} and recorded restore snapshot.',
            ),
          ),
        );
      }
    } on DirtyWorkingStateException catch (e) {
      if (!context.mounted) return;
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Overwrite Uncommitted Changes?'),
          content: Text(
            '${e.message}\n\nRestoring will overwrite current tracked files on disk, preserve all history, and create a new restore snapshot on the active branch.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Restore Files'),
            ),
          ],
        ),
      );
      if (confirm == true) {
        await appState.restoreSnapshot(
          snapshot.id,
          confirmOverwrite: true,
          createBranchIfNotHead: createBranch,
          newBranchName: createBranch ? newBranchName : null,
        );
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Restored to ${snapshot.id.substring(0, 8)}.'),
            ),
          );
        }
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Restore failed: $e')),
        );
      }
    }
  }

  Future<void> _editAnnotation(BuildContext context) async {
    final msgCtrl = TextEditingController(text: snapshot.message ?? '');
    final descCtrl = TextEditingController(
      text: snapshot.annotation?.description ?? '',
    );
    var opType = snapshot.annotation?.operationType ?? OperationType.normalSave;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Edit Snapshot Annotation'),
          content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: msgCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Snapshot Message',
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<OperationType>(
                  initialValue: opType,
                  decoration: const InputDecoration(labelText: 'Operation Type'),
                  items: OperationType.values
                      .map((e) => DropdownMenuItem(
                            value: e,
                            child: Text(e.displayName),
                          ))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setDialogState(() => opType = v);
                  },
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: descCtrl,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Notes / Annotation Description',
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
              child: const Text('Save Changes'),
            ),
          ],
        ),
      ),
    );

    if (saved == true) {
      await appState.updateSnapshotAnnotation(
        snapshotId: snapshot.id,
        description: descCtrl.text,
        message: msgCtrl.text,
        operationType: opType,
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Snapshot annotation updated.')),
        );
      }
    }
  }

  Future<void> _handleDelete(BuildContext context) async {
    final childCount =
        appState.snapshots.where((s) => s.parentId == snapshot.id).length;
    final isBranchHead =
        appState.branches.any((b) => b.headSnapshotId == snapshot.id);
    var gcBlobs = true;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Delete / Prune Snapshot?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Delete snapshot ${snapshot.id.substring(0, 8)}?\n\n'
                '$childCount child snapshot(s) will be reparented to its parent.'
                '${isBranchHead ? "\n\nWarning: this is currently a branch HEAD; the branch pointer will move back to its parent." : ""}',
              ),
              const SizedBox(height: 12),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Garbage-collect unreferenced blobs'),
                value: gcBlobs,
                onChanged: (v) => setDialogState(() => gcBlobs = v ?? true),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: AppTheme.statusError,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Delete Snapshot'),
            ),
          ],
        ),
      ),
    );

    if (confirm != true) return;
    try {
      final res = await appState.deleteSnapshot(
        snapshot.id,
        allowDeleteBranchHead: isBranchHead,
        gcUnreferencedObjects: gcBlobs,
      );
      if (context.mounted && res != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Deleted snapshot (${res.reparentedChildren} reparented, ${res.deletedObjects} unused blob(s) removed).',
            ),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Delete failed: $e')),
        );
      }
    }
  }

  Future<void> _editTags(BuildContext context) async {
    final ctrl = TextEditingController(text: snapshot.tags.join(', '));
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Edit Snapshot Tags'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(
            labelText: 'Tags (comma-separated)',
            hintText: 'boss, backup, mod, ending',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save Tags'),
          ),
        ],
      ),
    );
    if (saved == true) {
      final tags = ctrl.text
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      await appState.updateSnapshotTags(snapshot.id, tags);
    }
  }

  Future<void> _handlePatternExport(BuildContext context) async {
    final patternCtrl =
        TextEditingController(text: '{filename}{autoincrement:5}{ext}');
    final proceed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Export Files with Pattern'),
        content: SizedBox(
          width: 440,
          child: TextField(
            controller: patternCtrl,
            decoration: const InputDecoration(
              labelText: 'Filename Pattern',
              helperText:
                  'Tokens: {filename}, {ext}, {name}, {branch}, {snapshot}, {autoincrement:5}',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Choose Folder & Export'),
          ),
        ],
      ),
    );
    if (proceed != true) return;
    final destDir = await pickDirectoryPath(
      dialogTitle: 'Select Export Folder',
    );
    if (destDir == null) return;
    final written = await appState.exportSnapshotWithPattern(
      snapshot: snapshot,
      destinationDirPath: destDir,
      pattern: patternCtrl.text.trim().isEmpty
          ? '{filename}{autoincrement:5}{ext}'
          : patternCtrl.text.trim(),
    );
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Exported ${written.length} file(s) to $destDir')),
      );
    }
  }

  Future<void> _handleExportFiles(BuildContext context) async {
    final destDir = await pickDirectoryPath(
      dialogTitle: 'Select Export Folder for Snapshot Files',
    );
    if (destDir == null) return;
    try {
      final count = await appState.exportSnapshotFiles(snapshot, destDir);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Exported $count file(s) to $destDir')),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Export failed: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final parentSnap = compareAgainst ??
        (snapshot.parentId != null
            ? appState.snapshots
                .where((s) => s.id == snapshot.parentId)
                .firstOrNull
            : null);

    final diff = parentSnap != null
        ? appState.diffSnapshots(parentSnap, snapshot)
        : null;

    return Container(
      color: AppTheme.bgSurface,
      padding: const EdgeInsets.all(16),
      child: ListView(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  snapshot.isOrigin
                      ? 'vault-origin'
                      : (snapshot.message ?? 'Snapshot'),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (!snapshot.isOrigin) ...[
                IconButton(
                  icon: Icon(
                    snapshot.isPinned
                        ? Icons.push_pin
                        : Icons.push_pin_outlined,
                    size: 18,
                    color: snapshot.isPinned ? AppTheme.statusPending : null,
                  ),
                  tooltip: snapshot.isPinned
                      ? 'Unpin Snapshot (Protected)'
                      : 'Pin / Lock Snapshot',
                  onPressed: () => appState.toggleSnapshotPinned(snapshot),
                ),
                IconButton(
                  icon: const Icon(Icons.label_outline, size: 18),
                  tooltip: 'Edit Tags',
                  onPressed: () => _editTags(context),
                ),
                IconButton(
                  icon: const Icon(Icons.edit_note, size: 20),
                  tooltip: 'Edit Annotation / Message',
                  onPressed: () => _editAnnotation(context),
                ),
                PopupMenuButton<String>(
                  tooltip: 'Export Options',
                  icon: const Icon(Icons.folder_zip_outlined, size: 18),
                  onSelected: (v) {
                    if (v == 'normal') _handleExportFiles(context);
                    if (v == 'pattern') _handlePatternExport(context);
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: 'normal',
                      child: Text('Export Snapshot Files (Preserve Folders)'),
                    ),
                    PopupMenuItem(
                      value: 'pattern',
                      child: Text('Export with Pattern ({autoincrement})...'),
                    ),
                  ],
                ),
                IconButton(
                  icon: const Icon(
                    Icons.delete_outline,
                    size: 18,
                    color: AppTheme.statusError,
                  ),
                  tooltip: 'Delete / Prune Snapshot',
                  onPressed: () => _handleDelete(context),
                ),
                const SizedBox(width: 4),
                FilledButton.icon(
                  icon: const Icon(Icons.restore, size: 16),
                  label: const Text('Restore'),
                  onPressed: () => _handleRestore(context),
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          _MetaRow('ID', snapshot.id),
          _MetaRow('Parent', snapshot.parentId ?? 'None (Origin)'),
          _MetaRow('Branch', snapshot.branch),
          _MetaRow('Author', snapshot.author),
          _MetaRow(
            'Timestamp',
            DateFormat.yMMMd().add_Hms().format(snapshot.timestamp.toLocal()),
          ),
          if (snapshot.tags.isNotEmpty) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: snapshot.tags
                  .map((tag) => Chip(
                        label: Text('#$tag', style: const TextStyle(fontSize: 10)),
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                      ))
                  .toList(),
            ),
          ],
          if (appState.lastRestoreSnapshotId != null && !snapshot.isOrigin) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(Icons.undo, size: 16),
                label: const Text('Undo Last Restore'),
                onPressed: () async {
                  await appState.undoLastRestore();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Undid last restore.')),
                    );
                  }
                },
              ),
            ),
          ],
          if (snapshot.annotation != null) ...[
            const Divider(height: 20),
            Row(
              children: [
                const Text(
                  'Annotation',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
                const Spacer(),
                if (!snapshot.isOrigin)
                  TextButton.icon(
                    icon: const Icon(Icons.edit, size: 14),
                    label: const Text('Edit'),
                    onPressed: () => _editAnnotation(context),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            _MetaRow(
              'Operation',
              snapshot.annotation!.operationType.displayName,
            ),
            _MetaRow('Description', snapshot.annotation!.description),
            if (snapshot.annotation!.provenance != null)
              _MetaRow('Provenance', snapshot.annotation!.provenance!),
          ],
          if (!snapshot.isOrigin) ...[
            const Divider(height: 20),
            _LuaSnapshotPreviewSection(
              key: ValueKey('lua_${snapshot.id}'),
              appState: appState,
              snapshot: snapshot,
            ),
          ],
          if (diff != null && !snapshot.isOrigin) ...[
            const Divider(height: 20),
            Text(
              'Changes vs ${parentSnap!.isOrigin ? "vault-origin" : parentSnap.id.substring(0, 8)}',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                _DiffCountChip('Added', diff.added.length, AppTheme.statusClean),
                _DiffCountChip(
                  'Modified',
                  diff.modified.length,
                  AppTheme.statusPending,
                ),
                _DiffCountChip(
                  'Removed',
                  diff.removed.length,
                  AppTheme.statusError,
                ),
                _DiffCountChip(
                  'Unchanged',
                  diff.unchanged.length,
                  Colors.grey,
                ),
              ],
            ),
            const SizedBox(height: 8),
            ...diff.entries
                .where((e) => e.status != DiffStatus.unchanged)
                .map((e) {
              final (label, color) = switch (e.status) {
                DiffStatus.added => ('+ Added', AppTheme.statusClean),
                DiffStatus.removed => ('- Removed', AppTheme.statusError),
                DiffStatus.modified => ('~ Modified', AppTheme.statusPending),
                DiffStatus.unchanged => ('= Unchanged', Colors.grey),
              };
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: color,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        e.fileName,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.difference_outlined, size: 15),
                      tooltip: 'View Text / Hex Diff',
                      visualDensity: VisualDensity.compact,
                      onPressed: () async {
                        final textDiff = await appState.diffFileContent(
                          before: e.before,
                          after: e.after,
                        );
                        if (!context.mounted) return;
                        await showDialog<void>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: Text('Diff — ${e.fileName}'),
                            content: SizedBox(
                              width: 520,
                              child: SingleChildScrollView(
                                child: SelectableText(
                                  textDiff,
                                  style: const TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 11,
                                  ),
                                ),
                              ),
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(ctx),
                                child: const Text('Close'),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ],
                ),
              );
            }),
          ],
          const Divider(height: 20),
          Text(
            'File Tree (${snapshot.fileTree.length})',
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          if (snapshot.fileTree.isEmpty)
            Text(
              'Empty tree',
              style: TextStyle(fontSize: 12, color: Colors.grey.shade400),
            )
          else
            ...snapshot.fileTree.map(
              (f) => Card(
                color: AppTheme.bgElevated,
                margin: const EdgeInsets.only(bottom: 6),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        f.fileName,
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 12,
                        ),
                      ),
                      Text(
                        f.originalPath,
                        style: TextStyle(
                          fontSize: 10,
                          color: Colors.grey.shade400,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'SHA-256: ${f.sha256Hash}',
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 10,
                          color: Colors.grey.shade300,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _MetaRow extends StatelessWidget {
  final String label;
  final String value;

  const _MetaRow(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 82,
            child: Text(
              label,
              style: TextStyle(fontSize: 11, color: Colors.grey.shade400),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
            ),
          ),
        ],
      ),
    );
  }
}

class _DiffCountChip extends StatelessWidget {
  final String label;
  final int count;
  final Color color;

  const _DiffCountChip(this.label, this.count, this.color);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withValues(alpha: 0.7)),
      ),
      child: Text(
        '$label: $count',
        style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: color),
      ),
    );
  }
}

class _LuaSnapshotPreviewSection extends StatefulWidget {
  final AppState appState;
  final Snapshot snapshot;

  const _LuaSnapshotPreviewSection({
    super.key,
    required this.appState,
    required this.snapshot,
  });

  @override
  State<_LuaSnapshotPreviewSection> createState() =>
      _LuaSnapshotPreviewSectionState();
}

class _LuaSnapshotPreviewSectionState
    extends State<_LuaSnapshotPreviewSection> {
  bool _running = false;
  LuaViewerResult? _result;
  String? _statusMessage;

  Future<void> _matchAndPreview() async {
    setState(() {
      _running = true;
      _statusMessage = null;
    });
    try {
      final res = await widget.appState.matchAndRunLuaViewer(widget.snapshot);
      if (!mounted) return;
      if (res == null) {
        final viewerKey = widget.appState.computeSelectedGameViewerKey(
          snapshot: widget.snapshot,
        );
        setState(() {
          _result = null;
          _statusMessage =
              'No matching .lua viewer script found for key "$viewerKey".';
        });
      } else {
        setState(() {
          _result = res;
          _statusMessage =
              'Matched ${res.scriptFileName} (${res.engineUsed}) via ${res.matchedKey}';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _statusMessage = 'Viewer script error: $e';
        });
      }
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  Future<void> _importScript() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['lua'],
    );
    if (files.isEmpty || files.first.path == null) return;
    final imported =
        await widget.appState.importLuaViewerScript(files.first.path!);
    if (!mounted) return;
    setState(() {
      _statusMessage = 'Imported "${imported.fileName}". Click Match to run.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final viewerKey = widget.appState.computeSelectedGameViewerKey(
      snapshot: widget.snapshot,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Text(
              'Lua Viewer Preview',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            const Spacer(),
            TextButton.icon(
              icon: const Icon(Icons.upload_file, size: 14),
              label: const Text('Add .lua'),
              onPressed: _importScript,
            ),
            const SizedBox(width: 4),
            FilledButton.tonalIcon(
              icon: _running
                  ? const SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.play_arrow, size: 16),
              label: const Text('Match'),
              onPressed: _running ? null : _matchAndPreview,
            ),
          ],
        ),
        if (viewerKey != null) ...[
          const SizedBox(height: 4),
          SelectableText(
            'viewerKey: $viewerKey',
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 10,
              color: AppTheme.textMuted,
            ),
          ),
        ],
        if (_statusMessage != null) ...[
          const SizedBox(height: 6),
          Text(
            _statusMessage!,
            style: TextStyle(
              fontSize: 11,
              color: _result != null
                  ? AppTheme.statusClean
                  : AppTheme.textSecondary,
            ),
          ),
        ],
        if (_result != null) ...[
          const SizedBox(height: 8),
          if (_result!.customWidget != null)
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: 400,
                  maxHeight: 400,
                ),
                child: _result!.customWidget!,
              ),
            )
          else if (_result!.widgetTree != null)
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: 400,
                  maxHeight: 400,
                ),
                child: PreviewWidgetRenderer(
                  tree: _result!.widgetTree!,
                  snapshotFiles: widget.snapshot.fileTree
                      .map((e) => e.toJson())
                      .toList(),
                ),
              ),
            )
          else
            Card(
            color: AppTheme.bgElevated,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_result!.thumbnailPath != null &&
                      File(_result!.thumbnailPath!).existsSync()) ...[
                    Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          maxWidth: 400,
                          maxHeight: 400,
                        ),
                        child: AspectRatio(
                          aspectRatio: 1,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.file(
                              File(_result!.thumbnailPath!),
                              fit: BoxFit.contain,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  if (_result!.title != null)
                    Text(
                      _result!.title!,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  if (_result!.subtitle != null)
                    Text(
                      _result!.subtitle!,
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppTheme.accentSecondary,
                      ),
                    ),
                  if (_result!.summary != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      _result!.summary!,
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ],
                  if (_result!.icons.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: _result!.icons
                          .map((icon) => Chip(
                                label: Text(
                                  icon,
                                  style: const TextStyle(fontSize: 10),
                                ),
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                              ))
                          .toList(),
                    ),
                  ],
                  if (_result!.details.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    for (final entry in _result!.details.entries)
                      _MetaRow(entry.key, entry.value),
                  ],
                  if (_result!.links.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: _result!.links
                          .map((link) => Tooltip(
                                message: link.url,
                                child: Chip(
                                  avatar: const Icon(Icons.link, size: 14),
                                  label: Text(
                                    '${link.label}: ${link.url}',
                                    style: const TextStyle(fontSize: 10),
                                  ),
                                  visualDensity: VisualDensity.compact,
                                ),
                              ))
                          .toList(),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}
