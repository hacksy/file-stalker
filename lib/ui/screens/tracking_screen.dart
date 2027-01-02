import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../domain/models/annotation.dart';
import '../../domain/models/tracked_file.dart';
import '../../domain/models/tracking_target.dart';
import '../../services/app_state.dart';
import '../../services/directory_picker_helper.dart';
import '../../services/pattern_matcher.dart';
import '../../services/rom_tracker_helper.dart';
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
    final includeCtrl = TextEditingController();
    final excludeCtrl = TextEditingController(
      text: 'Window_TopX, Window_TopY, Window_SizeX, Window_SizeY',
    );
    String? selectedBranch;
    final branchNames = appState.branches.map((b) => b.name).toList();
    List<String> scannedValues = [];
    final selectedValues = <String>{};
    bool isScanning = false;
    String? scanMessage;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          void syncIncludeFromSelection() {
            final sorted = selectedValues.toList()..sort();
            includeCtrl.text = sorted.join(', ');
          }

          Future<void> scanValues() async {
            final key = keyCtrl.text.trim();
            if (key.isEmpty) {
              setDialogState(() {
                scanMessage = 'Enter a registry key path first.';
              });
              return;
            }
            setDialogState(() {
              isScanning = true;
              scanMessage = null;
            });
            try {
              final names = await WindowsRegistryTracker.listValueNames(key);
              final excludes = excludeCtrl.text
                  .split(',')
                  .map((e) => e.trim())
                  .where((e) => e.isNotEmpty)
                  .toList();
              setDialogState(() {
                isScanning = false;
                scannedValues = names;
                selectedValues
                  ..clear()
                  ..addAll(
                    names.where(
                      (n) => excludes.isEmpty ||
                          !PatternMatcher.isExcluded(
                            relativePath: n,
                            patterns: excludes,
                          ),
                    ),
                  );
                if (names.isEmpty) {
                  scanMessage = 'No values found (key may not exist yet).';
                } else {
                  syncIncludeFromSelection();
                  scanMessage =
                      'Found ${names.length} value(s). Uncheck noisy ones to skip them.';
                }
              });
            } catch (e) {
              setDialogState(() {
                isScanning = false;
                scanMessage = 'Scan failed: $e';
              });
            }
          }

          return AlertDialog(
          title: const Text('Track Windows Registry Key (Windows Only)'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: keyCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Registry Key Path *',
                    hintText: r'HKCU\Software\Team Cherry\Hollow Knight',
                    helperText:
                        'If missing, creates an empty state and retries every 1 minute while active',
                  ),
                ),
                if (WindowsRegistryTracker.isSupported) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      OutlinedButton.icon(
                        onPressed: isScanning ? null : scanValues,
                        icon: isScanning
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.search, size: 16),
                        label: const Text('Scan Existing Values'),
                      ),
                      if (scannedValues.isNotEmpty) ...[
                        const Spacer(),
                        TextButton(
                          onPressed: () {
                            setDialogState(() {
                              selectedValues
                                ..clear()
                                ..addAll(scannedValues);
                              syncIncludeFromSelection();
                            });
                          },
                          child: const Text('All'),
                        ),
                        TextButton(
                          onPressed: () {
                            setDialogState(() {
                              selectedValues.clear();
                              syncIncludeFromSelection();
                            });
                          },
                          child: const Text('None'),
                        ),
                      ],
                    ],
                  ),
                  if (scanMessage != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        scanMessage!,
                        style: Theme.of(ctx).textTheme.bodySmall,
                      ),
                    ),
                  if (scannedValues.isNotEmpty)
                    Container(
                      margin: const EdgeInsets.only(top: 6),
                      constraints: const BoxConstraints(maxHeight: 160),
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: Theme.of(ctx).dividerColor.withValues(alpha: 0.4),
                        ),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: scannedValues.length,
                        itemBuilder: (_, idx) {
                          final name = scannedValues[idx];
                          return CheckboxListTile(
                            dense: true,
                            controlAffinity: ListTileControlAffinity.leading,
                            title: Text(
                              name,
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 12,
                              ),
                            ),
                            value: selectedValues.contains(name),
                            onChanged: (checked) {
                              setDialogState(() {
                                if (checked == true) {
                                  selectedValues.add(name);
                                } else {
                                  selectedValues.remove(name);
                                }
                                syncIncludeFromSelection();
                              });
                            },
                          );
                        },
                      ),
                    ),
                ],
                const SizedBox(height: 10),
                TextField(
                  controller: includeCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Include Values (optional, comma-separated globs)',
                    hintText: 'Option_Level, Option_*, Key_*, Joy_*',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: excludeCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Exclude Noisy Values (optional, comma-separated)',
                    hintText: 'Window_TopX, Window_TopY, Window_SizeX, Window_SizeY',
                  ),
                ),
                const SizedBox(height: 10),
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
        );
        },
      ),
    );

    if (confirmed != true || keyCtrl.text.trim().isEmpty) return;
    final repo = appState.selectedRepository;
    if (repo == null) return;

    final includeValues = includeCtrl.text
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final excludeValues = excludeCtrl.text
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    try {
      final regDir = Directory(
        '${appState.layout.repoDir(repo.gameReference).path}/registry',
      );
      final regFile = await WindowsRegistryTracker.exportKeyToFile(
        keyPath: keyCtrl.text.trim(),
        outputDir: regDir,
        includeValues: includeValues,
        excludeValues: excludeValues,
      );
      appState.registryWatcher.registerKey(
        repositoryId: repo.id,
        keyPath: keyCtrl.text.trim(),
        outputDir: regDir,
        includeValues: includeValues,
        excludeValues: excludeValues,
      );
      await appState.addTrackingTarget(
        path: regFile.path,
        branchName: selectedBranch,
        isDirectory: false,
      );
      if (mounted) {
        final exists = await WindowsRegistryTracker.readExistsFromFile(
          regFile.path,
        );
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                exists
                    ? 'Tracking registry key: ${keyCtrl.text.trim()}'
                    : 'Key not found yet — saved empty state and will check every 1 min while active.',
              ),
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Registry tracking failed: $e')),
        );
      }
    }
  }

  Future<void> _addRomSaveFile() async {
    final files = await FilePicker.pickFiles();
    if (files.isEmpty || !mounted) return;
    final path = files.first.path;
    if (path == null || path.isEmpty) return;

    final kind = RomTrackerHelper.classifyFile(path);
    final title = RomTrackerHelper.normalizeRomTitle(path);
    final system = RomTrackerHelper.inferSystem(path);
    String? selectedBranch = switch (kind) {
      RomArtifactKind.saveState => 'save-states',
      RomArtifactKind.config => 'config',
      _ => null,
    };
    final branchNames = appState.branches.map((b) => b.name).toList();
    if (selectedBranch != null && !branchNames.contains(selectedBranch)) {
      branchNames.add(selectedBranch);
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Track ROM Save File'),
          content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (system != null)
                      Chip(
                        visualDensity: VisualDensity.compact,
                        label: Text(system),
                      ),
                    Chip(
                      visualDensity: VisualDensity.compact,
                      label: Text(kind.displayName),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  path,
                  style: Theme.of(ctx).textTheme.bodySmall,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                if (kind == RomArtifactKind.saveState) ...[
                  const SizedBox(height: 8),
                  const Text(
                    'Note: This looks like a save state rather than a battery/SRAM save.',
                    style: TextStyle(fontSize: 12, color: AppTheme.statusPending),
                  ),
                ],
                const SizedBox(height: 12),
                DropdownButtonFormField<String?>(
                  initialValue: selectedBranch,
                  decoration: const InputDecoration(
                    labelText: 'Target Branch (Optional Player / Slot)',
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
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final preset in const [
                      ('player-1', Icons.person_outline),
                      ('player-2', Icons.person_outline),
                      ('player-3', Icons.person_outline),
                      ('config', Icons.settings_outlined),
                    ])
                      ActionChip(
                        visualDensity: VisualDensity.compact,
                        avatar: Icon(preset.$2, size: 14),
                        label: Text(preset.$1),
                        onPressed: () {
                          setDialogState(() {
                            if (!branchNames.contains(preset.$1)) {
                              branchNames.add(preset.$1);
                            }
                            selectedBranch = preset.$1;
                          });
                        },
                      ),
                  ],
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
              child: const Text('Track Save File'),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true) return;
    try {
      await appState.addTrackingTarget(
        path: path,
        branchName: selectedBranch,
        isDirectory: false,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Tracking ROM save: $title')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to track ROM save: $e')),
        );
      }
    }
  }

  Future<void> _scanRomFolder() async {
    final dirPath = await pickDirectoryPath();
    if (dirPath == null || dirPath.isEmpty || !mounted) return;

    final groups = await RomTrackerHelper.scanDirectory(Directory(dirPath));
    if (!mounted) return;

    if (groups.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No ROM save files or save states found in folder.'),
        ),
      );
      return;
    }

    var batteryOnly = true;
    var separateStateBranch = true;
    final currentGameName = (appState.selectedGame?.name ?? '').toLowerCase();
    // Normally a game tracks a single save file: pre-select only a matching title.
    final selectedTitles = groups
        .where(
          (g) =>
              currentGameName.isNotEmpty &&
              (g.normalizedTitle.toLowerCase().contains(currentGameName) ||
                  currentGameName.contains(g.normalizedTitle.toLowerCase())),
        )
        .map((g) => g.normalizedTitle)
        .toSet();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Scan ROM / Emulator Folder'),
          content: SizedBox(
            width: 560,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Detected ${groups.length} game(s) in $dirPath',
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Battery / SRAM saves only'),
                  subtitle: const Text(
                    'Skips noisy save states (.state*, .ss*, .st*, .dst, .p2s)',
                  ),
                  value: batteryOnly,
                  onChanged: (v) => setDialogState(() => batteryOnly = v),
                ),
                if (!batteryOnly)
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Put save states in "save-states" branch'),
                    subtitle: const Text(
                      'Keeps battery saves on active branch and states isolated',
                    ),
                    value: separateStateBranch,
                    onChanged: (v) =>
                        setDialogState(() => separateStateBranch = v),
                  ),
                const SizedBox(height: 8),
                Container(
                  constraints: const BoxConstraints(maxHeight: 260),
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: Theme.of(ctx).dividerColor.withValues(alpha: 0.4),
                    ),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: groups.length,
                    itemBuilder: (_, idx) {
                      final g = groups[idx];
                      final sysLabel = g.system != null ? ' • ${g.system}' : '';
                      return CheckboxListTile(
                        dense: true,
                        controlAffinity: ListTileControlAffinity.leading,
                        value: selectedTitles.contains(g.normalizedTitle),
                        title: Text(
                          '${g.normalizedTitle}$sysLabel',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          '${g.batterySaves.length} save(s), ${g.saveStates.length} state(s)',
                        ),
                        onChanged: (checked) {
                          setDialogState(() {
                            if (checked == true) {
                              selectedTitles.add(g.normalizedTitle);
                            } else {
                              selectedTitles.remove(g.normalizedTitle);
                            }
                          });
                        },
                      );
                    },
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
              child: const Text('Track Selected'),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true || selectedTitles.isEmpty) return;

    var addedCount = 0;
    try {
      for (final g in groups) {
        if (!selectedTitles.contains(g.normalizedTitle)) continue;
        for (final f in g.batterySaves) {
          await appState.addTrackingTarget(path: f.path, isDirectory: false);
          addedCount++;
        }
        if (!batteryOnly) {
          for (final f in g.saveStates) {
            await appState.addTrackingTarget(
              path: f.path,
              branchName: separateStateBranch ? 'save-states' : null,
              isDirectory: false,
            );
            addedCount++;
          }
        }
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Added $addedCount ROM save target(s) to tracking.'),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('ROM scan tracking failed: $e')),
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
    var autoSnapshot = existing?.autoSnapshot ?? true;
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
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Create snapshot on change'),
                  subtitle: const Text(
                    'Off = tracked passively (included in snapshots, no auto-snapshot on change)',
                  ),
                  value: autoSnapshot,
                  onChanged: (v) => setDialogState(() => autoSnapshot = v),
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
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        icon: const Icon(Icons.videogame_asset_outlined, size: 16),
                        label: const Text('ROM Save Excludes'),
                        onPressed: () {
                          final existingList = excludesCtrl.text
                              .split(',')
                              .map((e) => e.trim())
                              .where((e) => e.isNotEmpty)
                              .toSet();
                          existingList
                              .addAll(RomTrackerHelper.defaultBatterySaveExcludes);
                          excludesCtrl.text = existingList.join(', ');
                        },
                      ),
                      OutlinedButton.icon(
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
                    ],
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
          autoSnapshot: autoSnapshot,
          excludePatterns: patterns,
        );
      } else {
        await appState.updateTrackingTarget(
          targetId: existing.id,
          branchName: selectedBranch,
          clearBranchName: selectedBranch == null,
          path: pathCtrl.text.trim(),
          isDirectory: isDir,
          autoSnapshot: autoSnapshot,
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
                  if (v == 'rom_file') _addRomSaveFile();
                  if (v == 'rom_scan') _scanRomFolder();
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(
                    value: 'rom_file',
                    child: Text('Track ROM Save File...'),
                  ),
                  const PopupMenuItem(
                    value: 'rom_scan',
                    child: Text('Find ROM Save in Folder...'),
                  ),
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
                        '${t.autoSnapshot ? "Auto-Snapshot" : "Passive (No Auto)"} • '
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
                            icon: Icon(
                              t.autoSnapshot ? Icons.bolt : Icons.bolt_outlined,
                              size: 18,
                              color: t.autoSnapshot
                                  ? AppTheme.statusClean
                                  : AppTheme.textSecondary,
                            ),
                            tooltip: t.autoSnapshot
                                ? 'Auto-snapshot ON (click for passive tracking)'
                                : 'Passive tracking (click to enable auto-snapshot)',
                            onPressed: () => appState.updateTrackingTarget(
                              targetId: t.id,
                              autoSnapshot: !t.autoSnapshot,
                            ),
                          ),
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
