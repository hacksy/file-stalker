import 'package:flutter/material.dart';

import '../../domain/exceptions/vault_exceptions.dart';
import '../../domain/models/snapshot.dart';
import '../../services/app_state.dart';
import '../widgets/commit_graph_widget.dart';
import 'snapshot_details_screen.dart';

class HistoryScreen extends StatefulWidget {
  final AppState appState;

  const HistoryScreen({super.key, required this.appState});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  Snapshot? _selectedSnapshot;

  Future<void> _createBranchDialog() async {
    final controller = TextEditingController();
    final branchName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Create Branch'),
        content: SizedBox(
          width: 360,
          child: TextField(
            controller: controller,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Branch Name',
              hintText: 'e.g. experimental-build',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Create'),
          ),
        ],
      ),
    );

    if (branchName == null || branchName.isEmpty) return;

    try {
      await widget.appState.createBranch(
        branchName,
        fromSnapshotId: _selectedSnapshot?.id,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Created branch "$branchName".')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to create branch: $e')),
        );
      }
    }
  }

  Future<void> _switchBranch(String targetBranch) async {
    final plan = await widget.appState.previewBranchSwitch(targetBranch);
    if (plan == null) return;

    try {
      await widget.appState.switchBranch(targetBranch, confirmOverwrite: false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Switched to branch "$targetBranch".')),
        );
      }
    } on DirtyWorkingStateException {
      if (!mounted) return;
      final changedCount = plan.fileChanges
          .where((e) => e.status.name != 'unchanged')
          .length;
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Switch to "$targetBranch"?'),
          content: Text(
            'Switching branches will update $changedCount tracked file(s) on disk'
            '${plan.hasUnsavedChanges ? " and overwrite uncommitted changes" : ""}.\n\n'
            'Do you want to proceed?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Switch & Update Files'),
            ),
          ],
        ),
      );
      if (confirm == true) {
        await widget.appState.switchBranch(targetBranch, confirmOverwrite: true);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Switched to branch "$targetBranch".')),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Branch switch failed: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final game = widget.appState.selectedGame;
    final repo = widget.appState.selectedRepository;

    if (game == null || repo == null) {
      return const Center(
        child: Text('Select or add a game in the Library to view its history.'),
      );
    }

    final snapshots = widget.appState.snapshots;
    final branches = widget.appState.branches;

    // Keep selected snapshot synced if it still belongs to this repo.
    final activeSelected = _selectedSnapshot != null &&
            snapshots.any((s) => s.id == _selectedSnapshot!.id)
        ? snapshots.firstWhere((s) => s.id == _selectedSnapshot!.id)
        : (snapshots.isNotEmpty ? snapshots.last : null);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
          child: Row(
            children: [
              Text(
                'History — ${game.name}',
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 20),
              const Text('Branch:', style: TextStyle(fontSize: 13)),
              const SizedBox(width: 8),
              DropdownButton<String>(
                value: branches.any((b) => b.name == repo.currentBranch)
                    ? repo.currentBranch
                    : null,
                items: branches
                    .map(
                      (b) => DropdownMenuItem(
                        value: b.name,
                        child: Text(b.name),
                      ),
                    )
                    .toList(),
                onChanged: (v) {
                  if (v != null && v != repo.currentBranch) {
                    _switchBranch(v);
                  }
                },
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                icon: const Icon(Icons.call_split, size: 16),
                label: const Text('New Branch'),
                onPressed: _createBranchDialog,
              ),
              const Spacer(),
              Text(
                '${snapshots.length} snapshots • ${branches.length} branches',
                style: TextStyle(fontSize: 12, color: Colors.grey.shade400),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: Row(
            children: [
              Expanded(
                flex: 3,
                child: CommitGraphWidget(
                  snapshots: snapshots,
                  branches: branches,
                  currentBranch: repo.currentBranch,
                  selectedSnapshotId: activeSelected?.id,
                  onSelectSnapshot: (s) =>
                      setState(() => _selectedSnapshot = s),
                ),
              ),
              const VerticalDivider(width: 1),
              Expanded(
                flex: 2,
                child: activeSelected == null
                    ? const Center(child: Text('Select a snapshot to inspect.'))
                    : SnapshotDetailsPanel(
                        appState: widget.appState,
                        snapshot: activeSelected,
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
