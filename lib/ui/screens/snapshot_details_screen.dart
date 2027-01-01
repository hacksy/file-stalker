import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../domain/exceptions/vault_exceptions.dart';
import '../../domain/models/snapshot.dart';
import '../../services/app_state.dart';
import '../theme/app_theme.dart';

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
    try {
      await appState.restoreSnapshot(snapshot.id, confirmOverwrite: false);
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
            '${e.message}\n\nRestoring will overwrite current tracked files on disk, preserve all history, and create a new restore snapshot on the current branch.',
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
        await appState.restoreSnapshot(snapshot.id, confirmOverwrite: true);
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Restored to ${snapshot.id.substring(0, 8)}.',
              ),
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
              if (!snapshot.isOrigin)
                FilledButton.icon(
                  icon: const Icon(Icons.restore, size: 16),
                  label: const Text('Restore'),
                  onPressed: () => _handleRestore(context),
                ),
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
          if (snapshot.annotation != null) ...[
            const Divider(height: 20),
            const Text(
              'Annotation',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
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
