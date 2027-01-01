import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../services/app_state.dart';
import '../theme/app_theme.dart';

class GameDetailsScreen extends StatelessWidget {
  final AppState appState;

  const GameDetailsScreen({super.key, required this.appState});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: appState,
      builder: (context, _) {
        final game = appState.selectedGame;
        final repo = appState.selectedRepository;

        if (game == null) {
          return Scaffold(
            appBar: AppBar(title: const Text('Game Details')),
            body: const Center(child: Text('No game selected.')),
          );
        }

        final latestSnap = appState.snapshots
            .where((s) => !s.isOrigin)
            .fold<dynamic>(null, (prev, s) {
          if (prev == null) return s;
          return s.timestamp.isAfter(prev.timestamp) ? s : prev;
        });

        return Scaffold(
          appBar: AppBar(
            title: Text(game.name),
            actions: [
              if (game.provider.id != 'steam')
                TextButton.icon(
                  icon: const Icon(Icons.link, size: 18),
                  label: const Text('Link to Steam'),
                  onPressed: () async {
                    final appIdCtrl = TextEditingController();
                    var fetchCover = true;
                    final confirmed = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => StatefulBuilder(
                        builder: (ctx, setDialogState) => AlertDialog(
                          title: Text('Migrate "${game.name}" to Steam'),
                          content: SizedBox(
                            width: 420,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                TextField(
                                  controller: appIdCtrl,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(
                                    labelText: 'Steam AppID *',
                                    hintText: 'e.g. 900270 for Reventure',
                                    helperText:
                                        'Preserves all snapshots, branches, and tracking rules',
                                  ),
                                ),
                                const SizedBox(height: 8),
                                CheckboxListTile(
                                  contentPadding: EdgeInsets.zero,
                                  title: const Text('Fetch Steam cover artwork'),
                                  value: fetchCover,
                                  onChanged: (v) => setDialogState(
                                    () => fetchCover = v ?? true,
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
                              child: const Text('Migrate to Steam'),
                            ),
                          ],
                        ),
                      ),
                    );
                    if (confirmed == true && appIdCtrl.text.trim().isNotEmpty) {
                      await appState.migrateSelectedGameToSteam(
                        steamAppId: appIdCtrl.text.trim(),
                        fetchCover: fetchCover,
                      );
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'Linked "${game.name}" to Steam AppID ${appIdCtrl.text.trim()}.',
                            ),
                          ),
                        );
                      }
                    }
                  },
                ),
              IconButton(
                icon: const Icon(Icons.delete_outline, color: AppTheme.statusError),
                tooltip: 'Remove Game from Library',
                onPressed: () async {
                  final confirm = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text('Remove Game?'),
                      content: Text(
                        'Remove "${game.name}" and its repository metadata from File Stalker?',
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx, false),
                          child: const Text('Cancel'),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.pop(ctx, true),
                          child: const Text('Remove'),
                        ),
                      ],
                    ),
                  );
                  if (confirm == true) {
                    await appState.deleteSelectedGame();
                    if (context.mounted) Navigator.pop(context);
                  }
                },
              ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Column(
                    children: [
                      SizedBox(
                        width: 150,
                        height: 215,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: game.coverImagePath != null &&
                                  File(game.coverImagePath!).existsSync()
                              ? Image.file(
                                  File(game.coverImagePath!),
                                  fit: BoxFit.cover,
                                )
                              : Container(
                                  color: AppTheme.bgElevated,
                                  child: const Icon(Icons.sports_esports, size: 48),
                                ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        width: 150,
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.image_outlined, size: 14),
                          label: const Text('Thumbnail', style: TextStyle(fontSize: 12)),
                          onPressed: () async {
                            final files = await FilePicker.pickFiles(
                              type: FileType.image,
                            );
                            if (files.isNotEmpty && files.first.path != null) {
                              await appState.updateSelectedGameCover(
                                files.first.path!,
                              );
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(width: 20),
                  Expanded(
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _InfoRow('Provider', game.provider.displayName),
                            _InfoRow('Provider ID', game.providerId),
                            _InfoRow('Platform', game.platform.displayName),
                            _InfoRow(
                              'Install Directory',
                              game.installDir ?? 'Not specified',
                            ),
                            _InfoRow(
                              'Executable',
                              game.executablePath ?? 'Not specified',
                            ),
                            _InfoRow(
                              'Repository Status',
                              game.repositoryStatus.displayName,
                            ),
                            if (repo != null) ...[
                              _InfoRow('Game Reference', repo.gameReference),
                              _InfoRow('Active Branch', repo.currentBranch),
                            ],
                            const SizedBox(height: 8),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SizedBox(
                                  width: 140,
                                  child: Text(
                                    'Tags',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: Colors.grey.shade400,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      for (final tag in game.tags)
                                        Chip(
                                          label: Text(
                                            '#$tag',
                                            style: const TextStyle(fontSize: 11),
                                          ),
                                          visualDensity: VisualDensity.compact,
                                          padding: EdgeInsets.zero,
                                        ),
                                      TextButton.icon(
                                        icon: const Icon(Icons.label_outline, size: 14),
                                        label: const Text('Edit Tags'),
                                        onPressed: () async {
                                          final ctrl = TextEditingController(
                                            text: game.tags.join(', '),
                                          );
                                          final saved = await showDialog<bool>(
                                            context: context,
                                            builder: (ctx) => AlertDialog(
                                              title: Text('Edit Tags — ${game.name}'),
                                              content: TextField(
                                                controller: ctrl,
                                                decoration: const InputDecoration(
                                                  labelText: 'Tags (comma-separated)',
                                                  hintText: 'rpg, snes, backlog, favorite',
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
                                            await appState.updateSelectedGameTags(
                                              ctrl.text
                                                  .split(',')
                                                  .map((e) => e.trim())
                                                  .where((e) => e.isNotEmpty)
                                                  .toList(),
                                            );
                                          }
                                        },
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Branches (${appState.branches.length})',
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 8),
                            if (appState.branches.isEmpty)
                              const Text('No branches.')
                            else
                              ...appState.branches.map(
                                (b) => ListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  leading: Icon(
                                    Icons.call_split,
                                    size: 18,
                                    color: b.name == repo?.currentBranch
                                        ? AppTheme.statusClean
                                        : Colors.grey,
                                  ),
                                  title: Text(b.name),
                                  subtitle: Text(
                                    'HEAD: ${b.headSnapshotId.substring(0, 8)}'
                                    '${b.targetDir != null ? "\nDir: ${b.targetDir!}" : ""}',
                                    style: const TextStyle(
                                      fontFamily: 'monospace',
                                      fontSize: 11,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Tracked Files (${appState.trackedFiles.length})',
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 8),
                            if (appState.trackedFiles.isEmpty)
                              const Text('No files tracked yet.')
                            else
                              ...appState.trackedFiles.map(
                                (f) => ListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(f.fileName),
                                  subtitle: Text(
                                    f.originalPath,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                  trailing: Text(
                                    f.status.displayName,
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (latestSnap != null) ...[
                const SizedBox(height: 16),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Latest Snapshot',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 8),
                        _InfoRow('Snapshot ID', latestSnap.id),
                        _InfoRow('Message', latestSnap.message ?? '—'),
                        _InfoRow('Branch', latestSnap.branch),
                        _InfoRow(
                          'Timestamp',
                          DateFormat.yMMMd()
                              .add_Hms()
                              .format(latestSnap.timestamp.toLocal()),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;

  const _InfoRow(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 140,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                color: Colors.grey.shade400,
              ),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }
}
