import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/exceptions/vault_exceptions.dart';
import '../../domain/models/snapshot.dart';
import '../../services/app_state.dart';
import '../../services/directory_picker_helper.dart';
import '../../services/web_export_service.dart';
import '../theme/app_theme.dart';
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
  String _search = '';

  Future<void> _createBranchDialog() async {
    final controller = TextEditingController();
    final targetDirCtrl = TextEditingController();
    final descCtrl = TextEditingController();

    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Create Branch'),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: controller,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Branch Name *',
                  hintText: 'e.g. modded-install or rom-set-us',
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: targetDirCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Mapped Directory (Optional)',
                        hintText: 'For divergent installs, mods, or save slots',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: () async {
                      final dir = await pickDirectoryPath();
                      if (dir != null) targetDirCtrl.text = dir;
                    },
                    child: const Text('Browse'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: descCtrl,
                decoration: const InputDecoration(
                  labelText: 'Description (Optional)',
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
            child: const Text('Create Branch'),
          ),
        ],
      ),
    );

    final branchName = controller.text.trim();
    if (result != true || branchName.isEmpty) return;

    try {
      await widget.appState.createBranch(
        branchName,
        fromSnapshotId: _selectedSnapshot?.id,
        targetDir: targetDirCtrl.text.trim().isEmpty
            ? null
            : targetDirCtrl.text.trim(),
        description:
            descCtrl.text.trim().isEmpty ? null : descCtrl.text.trim(),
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

  Future<void> _editBranchDialog(String branchName) async {
    final existing = widget.appState.branches
        .where((b) => b.name == branchName)
        .firstOrNull;
    if (existing == null) return;

    final nameCtrl = TextEditingController(text: branchName);
    final targetDirCtrl = TextEditingController(text: existing.targetDir ?? '');
    final descCtrl = TextEditingController(text: existing.description ?? '');

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Edit Branch "$branchName"'),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Branch Name',
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: targetDirCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Mapped Directory (Optional)',
                        hintText: 'Leave empty to use default tracking path',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: () async {
                      final dir = await pickDirectoryPath();
                      if (dir != null) targetDirCtrl.text = dir;
                    },
                    child: const Text('Browse'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: descCtrl,
                decoration: const InputDecoration(
                  labelText: 'Description (Optional)',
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
            child: const Text('Save Branch'),
          ),
        ],
      ),
    );

    if (saved == true) {
      var activeName = branchName;
      final requestedName = nameCtrl.text.trim();
      if (requestedName.isNotEmpty && requestedName != branchName) {
        await widget.appState.renameBranch(branchName, requestedName);
        activeName = requestedName;
      }
      await widget.appState.updateBranchMetadata(
        branchName: activeName,
        targetDir: targetDirCtrl.text.trim(),
        clearTargetDir: targetDirCtrl.text.trim().isEmpty,
        description: descCtrl.text.trim(),
        clearDescription: descCtrl.text.trim().isEmpty,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Updated branch "$activeName".')),
        );
      }
    }
  }

  Future<void> _shareBundle(String scope) async {
    final repo = widget.appState.selectedRepository;
    final game = widget.appState.selectedGame;
    if (repo == null || game == null) return;
    final destDir = await pickDirectoryPath(
      dialogTitle: 'Select Folder to Save Share Bundle',
    );
    if (destDir == null) return;
    final safeName = game.name.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final dest = '$destDir/${safeName}_$scope.bundle.json';
    await widget.appState.exportShareBundle(
      scope: scope,
      destinationFilePath: dest,
      branchName: scope == 'branch' ? repo.currentBranch : null,
    );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Exported $scope share bundle to $dest')),
      );
    }
  }

  Future<void> _importBundle() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    if (files.isEmpty || files.first.path == null) return;
    final count = await widget.appState.importShareBundle(files.first.path!);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Imported $count snapshot(s) from bundle.')),
      );
    }
  }

  Future<void> _exportWebDialog() async {
    final game = widget.appState.selectedGame;
    final repo = widget.appState.selectedRepository;
    if (game == null || repo == null) return;

    final repoNameCtrl = TextEditingController(
      text: widget.appState.suggestSelectedGameWebRepoName() ?? 'game-web',
    );
    var includeAllBranches = true;
    var includeAnnotations = true;
    var includeTags = true;
    var enableDownloads = false; // disabled by default
    var generateThumbnails = true;
    var initGitRepo = true;

    final proceed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Export Web / GitHub Pages'),
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: repoNameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'GitHub Repository Name',
                    helperText:
                        'e.g. steam-elden-ring-web or rom-legend-of-zelda-web',
                  ),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Include all parallel branches'),
                  subtitle: Text(
                    includeAllBranches
                        ? 'Exports main and all parallel branches'
                        : 'Exports current branch (${repo.currentBranch}) only',
                  ),
                  value: includeAllBranches,
                  onChanged: (v) => setDialogState(() => includeAllBranches = v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Include annotations & tags'),
                  value: includeAnnotations && includeTags,
                  onChanged: (v) => setDialogState(() {
                    includeAnnotations = v;
                    includeTags = v;
                  }),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Generate thumbnails via Lua/Dart previewers'),
                  value: generateThumbnails,
                  onChanged: (v) => setDialogState(() => generateThumbnails = v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Enable click-to-download links'),
                  subtitle: const Text('Disabled by default for privacy/size'),
                  value: enableDownloads,
                  onChanged: (v) => setDialogState(() => enableDownloads = v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Initialize Git repo for GitHub Pages'),
                  value: initGitRepo,
                  onChanged: (v) => setDialogState(() => initGitRepo = v),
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
              child: const Text('Choose Folder & Export'),
            ),
          ],
        ),
      ),
    );

    if (proceed != true) return;
    final parentDir = await pickDirectoryPath(
      dialogTitle: 'Select Output Folder for Static Web Export',
    );
    if (parentDir == null) return;

    final res = await widget.appState.exportSelectedGameWebSite(
      WebExportOptions(
        repoName: repoNameCtrl.text.trim(),
        outputParentDir: parentDir,
        includeAllBranches: includeAllBranches,
        selectedBranch: repo.currentBranch,
        includeAnnotations: includeAnnotations,
        includeTags: includeTags,
        enableDownloads: enableDownloads,
        generateThumbnails: generateThumbnails,
        initGitRepo: initGitRepo,
      ),
    );

    if (mounted && res != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Exported ${res.exportedSnapshots} snapshot(s) across ${res.exportedBranches} branch(es) to ${res.outputDir.path}',
          ),
        ),
      );
    }
  }

  Future<void> _exportHistory() async {
    final game = widget.appState.selectedGame;
    final defaultName =
        '${(game?.name ?? 'history').replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_')}_history.json';
    final destDir = await pickDirectoryPath(
      dialogTitle: 'Select Folder to Export Snapshot History JSON',
    );
    if (destDir == null) return;
    final dest = '$destDir/$defaultName';
    await widget.appState.exportSelectedHistoryJson(dest);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Exported history JSON to $dest')),
      );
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

    final allSnapshots = widget.appState.snapshots;
    final snapshots = _search.isEmpty
        ? allSnapshots
        : allSnapshots.where((s) {
            final q = _search.toLowerCase();
            return (s.message?.toLowerCase().contains(q) ?? false) ||
                s.branch.toLowerCase().contains(q) ||
                s.id.toLowerCase().contains(q) ||
                (s.annotation?.description.toLowerCase().contains(q) ?? false);
          }).toList();
    final branches = widget.appState.branches;
    final activeBranchObj =
        branches.where((b) => b.name == repo.currentBranch).firstOrNull;

    // Keep selected snapshot synced if it still belongs to this repo.
    final activeSelected = _selectedSnapshot != null &&
            allSnapshots.any((s) => s.id == _selectedSnapshot!.id)
        ? allSnapshots.firstWhere((s) => s.id == _selectedSnapshot!.id)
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
              const SizedBox(width: 16),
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
                        child: Text(
                          b.targetDir != null
                              ? '${b.name} (${b.targetDir!.split(RegExp(r'[\\/]')).last})'
                              : b.name,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (v) {
                  if (v != null && v != repo.currentBranch) {
                    _switchBranch(v);
                  }
                },
              ),
              const SizedBox(width: 4),
              IconButton(
                icon: const Icon(Icons.edit_outlined, size: 18),
                tooltip: 'Edit Active Branch Mapping',
                onPressed: () => _editBranchDialog(repo.currentBranch),
              ),
              const SizedBox(width: 4),
              SizedBox(
                width: 200,
                child: TextField(
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search, size: 16),
                    hintText: 'Filter snapshots...',
                  ),
                  onChanged: (v) => setState(() => _search = v),
                ),
              ),
              const Spacer(),
              PopupMenuButton<String>(
                tooltip: 'Share / Import Bundles',
                icon: const Icon(Icons.share_outlined, size: 18),
                onSelected: (value) {
                  switch (value) {
                    case 'share_branch':
                      _shareBundle('branch');
                    case 'share_game':
                      _shareBundle('game');
                    case 'import_bundle':
                      _importBundle();
                    case 'export_web':
                      _exportWebDialog();
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'share_branch',
                    child: Text('Share Current Branch Bundle'),
                  ),
                  PopupMenuItem(
                    value: 'share_game',
                    child: Text('Share Whole Game Bundle'),
                  ),
                  PopupMenuItem(
                    value: 'export_web',
                    child: Text('Export Web / GitHub Pages...'),
                  ),
                  PopupMenuDivider(),
                  PopupMenuItem(
                    value: 'import_bundle',
                    child: Text('Import Share Bundle...'),
                  ),
                ],
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.file_download_outlined, size: 16),
                label: const Text('Export JSON'),
                onPressed: _exportHistory,
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                icon: const Icon(Icons.call_split, size: 16),
                label: const Text('New Branch'),
                onPressed: _createBranchDialog,
              ),
            ],
          ),
        ),
        if (branches.isNotEmpty)
          Container(
            height: 44,
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            decoration: const BoxDecoration(
              color: AppTheme.bgElevated,
              border: Border(
                bottom: BorderSide(color: AppTheme.borderSubtle),
              ),
            ),
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: branches.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final b = branches[index];
                final isActive = b.name == repo.currentBranch;
                final count = allSnapshots
                    .where((s) => !s.isOrigin && s.branch == b.name)
                    .length;
                final laneColor = CommitGraphWidget.laneColors[
                    index % CommitGraphWidget.laneColors.length];
                return ActionChip(
                  avatar: Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: laneColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  label: Text(
                    '${b.name} ($count)${isActive ? " • ACTIVE" : ""}',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                  backgroundColor: isActive
                      ? laneColor.withValues(alpha: 0.18)
                      : AppTheme.bgSurface,
                  side: BorderSide(
                    color: isActive ? laneColor : AppTheme.borderSubtle,
                  ),
                  visualDensity: VisualDensity.compact,
                  tooltip:
                      'HEAD: ${b.headSnapshotId.substring(0, 8)}${b.targetDir != null ? "\nDir: ${b.targetDir}" : ""}',
                  onPressed: () {
                    if (!isActive) _switchBranch(b.name);
                  },
                );
              },
            ),
          ),
        if (activeBranchObj?.targetDir != null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
            color: AppTheme.bgElevated,
            child: Text(
              'Branch directory mapping: ${activeBranchObj!.targetDir!}'
              '${activeBranchObj.description != null ? "  •  ${activeBranchObj.description!}" : ""}',
              style: const TextStyle(
                fontSize: 11,
                fontFamily: 'monospace',
                color: AppTheme.accentSecondary,
              ),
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
