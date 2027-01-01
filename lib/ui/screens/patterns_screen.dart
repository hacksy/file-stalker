import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../domain/models/game.dart';
import '../../domain/models/game_pattern.dart';
import '../../services/app_state.dart';
import '../../services/directory_picker_helper.dart';
import '../../services/pattern_matcher.dart';
import '../theme/app_theme.dart';

class PatternsScreen extends StatefulWidget {
  final AppState appState;

  const PatternsScreen({super.key, required this.appState});

  @override
  State<PatternsScreen> createState() => _PatternsScreenState();
}

class _PatternsScreenState extends State<PatternsScreen> {
  static const _uuid = Uuid();
  String _search = '';
  bool _currentPlatformOnly = false;
  Map<String, ({String resolvedPath, bool exists})> _matches = {};
  bool _scanning = false;

  Future<void> _scanLocalMatches() async {
    setState(() => _scanning = true);
    try {
      final results = await widget.appState.detectMatchingPatterns(
        currentPlatformOnly: _currentPlatformOnly,
      );
      if (mounted) {
        setState(() {
          _matches = {
            for (final r in results)
              r.pattern.id: (resolvedPath: r.resolvedPath, exists: r.exists),
          };
        });
      }
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _openPatternEditor([GamePatternDefinition? existing]) async {
    final nameCtrl = TextEditingController(text: existing?.gameName ?? '');
    final pathCtrl = TextEditingController(text: existing?.pathTemplate ?? '');
    final excludesCtrl = TextEditingController(
      text: (existing?.excludePatterns ?? const []).join(', '),
    );
    final descCtrl = TextEditingController(text: existing?.description ?? '');
    final platforms = Set<String>.from(
      existing?.platformTags ?? [PatternMatcher.currentPlatformTag],
    );
    var provider = existing?.provider ?? GameProviderType.other;
    var isDir = existing?.isDirectory ?? true;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(existing == null ? 'New Game Pattern' : 'Edit Game Pattern'),
          content: SizedBox(
            width: 500,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(labelText: 'Game Name *'),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<GameProviderType>(
                    initialValue: provider,
                    decoration: const InputDecoration(labelText: 'Source / Provider'),
                    items: GameProviderType.values
                        .map((p) => DropdownMenuItem(value: p, child: Text(p.displayName)))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setDialogState(() => provider = v);
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: pathCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Path Template *',
                      hintText: r'e.g. %APPDATA%\MyGame\saves or $HOME/.saves/game',
                    ),
                  ),
                  const SizedBox(height: 10),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Track as recursive folder'),
                    value: isDir,
                    onChanged: (v) => setDialogState(() => isDir = v),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Platform Tags',
                    style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    children: ['windows', 'macos', 'linux', 'android'].map((tag) {
                      final selected = platforms.contains(tag);
                      return FilterChip(
                        label: Text(tag),
                        selected: selected,
                        onSelected: (v) {
                          setDialogState(() {
                            if (v) {
                              platforms.add(tag);
                            } else {
                              platforms.remove(tag);
                            }
                          });
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: excludesCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Exclusion Patterns (comma-separated)',
                      hintText: '*.tmp, *.bak, cache/',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: descCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(labelText: 'Description (Optional)'),
                  ),
                ],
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
              child: const Text('Save Pattern'),
            ),
          ],
        ),
      ),
    );

    if (saved == true &&
        nameCtrl.text.trim().isNotEmpty &&
        pathCtrl.text.trim().isNotEmpty) {
      final excludes = excludesCtrl.text
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      final pattern = GamePatternDefinition(
        id: existing?.id ?? 'custom_${_uuid.v4()}',
        gameName: nameCtrl.text.trim(),
        provider: provider,
        platformTags: platforms.toList(),
        pathTemplate: pathCtrl.text.trim(),
        isDirectory: isDir,
        excludePatterns: excludes,
        description: descCtrl.text.trim().isEmpty ? null : descCtrl.text.trim(),
        isBuiltIn: existing?.isBuiltIn ?? false,
      );
      await widget.appState.saveGamePattern(pattern);
    }
  }

  Future<void> _exportPatterns() async {
    final destDir = await pickDirectoryPath(
      dialogTitle: 'Select Folder to Export Game Patterns JSON',
    );
    if (destDir == null) return;
    final dest = '$destDir/file_stalker_patterns.json';
    await widget.appState.exportGamePatternsJson(dest);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Exported patterns to $dest')),
      );
    }
  }

  Future<void> _importPatterns() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    if (files.isEmpty || files.first.path == null) return;
    final count = await widget.appState.importGamePatternsJson(files.first.path!);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Imported $count game pattern(s).')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentOs = PatternMatcher.currentPlatformTag;
    final patterns = widget.appState.gamePatterns.where((p) {
      if (_currentPlatformOnly && !p.matchesPlatform(currentOs)) return false;
      if (_search.isEmpty) return true;
      final q = _search.toLowerCase();
      return p.gameName.toLowerCase().contains(q) ||
          p.pathTemplate.toLowerCase().contains(q) ||
          (p.description?.toLowerCase().contains(q) ?? false);
    }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
          child: Row(
            children: [
              const Text(
                'Game Patterns',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              ),
              const SizedBox(width: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 260),
                child: TextField(
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search, size: 18),
                    hintText: 'Search patterns...',
                  ),
                  onChanged: (v) => setState(() => _search = v),
                ),
              ),
              const SizedBox(width: 10),
              FilterChip(
                label: Text('OS: $currentOs only'),
                selected: _currentPlatformOnly,
                onSelected: (v) => setState(() => _currentPlatformOnly = v),
              ),
              const Spacer(),
              OutlinedButton.icon(
                icon: const Icon(Icons.file_upload_outlined, size: 16),
                label: const Text('Import'),
                onPressed: _importPatterns,
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                icon: const Icon(Icons.file_download_outlined, size: 16),
                label: const Text('Export'),
                onPressed: _exportPatterns,
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                icon: _scanning
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.radar, size: 16),
                label: const Text('Detect Local'),
                onPressed: _scanning ? null : _scanLocalMatches,
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                icon: const Icon(Icons.add, size: 16),
                label: const Text('New Pattern'),
                onPressed: () => _openPatternEditor(),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: patterns.isEmpty
              ? Center(
                  child: Text(
                    'No matching game patterns.',
                    style: TextStyle(color: Colors.grey.shade400),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: patterns.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final pattern = patterns[index];
                    final match = _matches[pattern.id];
                    return Card(
                      child: ListTile(
                        leading: Icon(
                          pattern.isDirectory
                              ? Icons.folder_copy_outlined
                              : Icons.insert_drive_file_outlined,
                          color: match?.exists == true
                              ? AppTheme.statusClean
                              : AppTheme.accentPrimary,
                        ),
                        title: Row(
                          children: [
                            Text(
                              pattern.gameName,
                              style: const TextStyle(fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(width: 8),
                            _Tag(pattern.provider.displayName, AppTheme.accentPrimary),
                            const SizedBox(width: 6),
                            for (final os in pattern.platformTags) ...[
                              _Tag(os, AppTheme.accentSecondary),
                              const SizedBox(width: 4),
                            ],
                            if (match != null)
                              _Tag(
                                match.exists ? 'Detected' : 'Not Found',
                                match.exists
                                    ? AppTheme.statusClean
                                    : AppTheme.textMuted,
                              ),
                          ],
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const SizedBox(height: 4),
                            Text(
                              pattern.pathTemplate,
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 11,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                            if (pattern.excludePatterns.isNotEmpty)
                              Text(
                                'Excludes: ${pattern.excludePatterns.join(', ')}',
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: AppTheme.textMuted,
                                ),
                              ),
                          ],
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (match?.exists == true)
                              IconButton(
                                icon: const Icon(
                                  Icons.add_circle_outline,
                                  size: 18,
                                  color: AppTheme.statusClean,
                                ),
                                tooltip: 'Add Game from Detected Pattern',
                                onPressed: () async {
                                  await widget.appState.addManualGame(
                                    name: pattern.gameName,
                                    provider: pattern.provider,
                                    installDir: pattern.isDirectory
                                        ? match!.resolvedPath
                                        : null,
                                    initialFolderPaths: pattern.isDirectory
                                        ? [match!.resolvedPath]
                                        : const [],
                                    initialFilePaths: pattern.isDirectory
                                        ? const []
                                        : [match!.resolvedPath],
                                    initialExcludePatterns:
                                        pattern.excludePatterns,
                                  );
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          'Added "${pattern.gameName}" from detected pattern.',
                                        ),
                                      ),
                                    );
                                  }
                                },
                              ),
                            IconButton(
                              icon: const Icon(Icons.edit_outlined, size: 18),
                              tooltip: 'Edit Pattern',
                              onPressed: () => _openPatternEditor(pattern),
                            ),
                            if (!pattern.isBuiltIn)
                              IconButton(
                                icon: const Icon(
                                  Icons.delete_outline,
                                  size: 18,
                                  color: AppTheme.statusError,
                                ),
                                tooltip: 'Delete Custom Pattern',
                                onPressed: () =>
                                    widget.appState.deleteGamePattern(pattern.id),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _Tag extends StatelessWidget {
  final String label;
  final Color color;

  const _Tag(this.label, this.color);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: color.withValues(alpha: 0.6)),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: color),
      ),
    );
  }
}
