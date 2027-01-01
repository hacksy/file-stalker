import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/models/game.dart';
import '../../services/app_state.dart';
import '../../services/directory_picker_helper.dart';
import '../../services/steam_discovery_service.dart';
import '../theme/app_theme.dart';

class AddGameDialog extends StatefulWidget {
  final AppState appState;

  const AddGameDialog({super.key, required this.appState});

  @override
  State<AddGameDialog> createState() => _AddGameDialogState();
}

class _AddGameDialogState extends State<AddGameDialog>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  // Steam discovery state
  bool _loadingSteam = true;
  List<SteamDiscoveredGame> _steamGames = [];
  String _steamFilter = '';
  SteamDiscoveredGame? _selectedSteamGame;

  // Manual / Non-Steam addition state
  final _nameController = TextEditingController();
  final _installDirController = TextEditingController();
  final _exeController = TextEditingController();
  final _excludeController = TextEditingController();
  GameProviderType _manualProvider = GameProviderType.manual;
  GamePlatform _manualPlatform = Platform.isMacOS
      ? GamePlatform.macos
      : Platform.isLinux
          ? GamePlatform.linux
          : Platform.isAndroid
              ? GamePlatform.android
              : GamePlatform.windows;
  String? _coverImagePath;

  // Initial tracked files & folders (optional, explicit user selection)
  final List<String> _initialFiles = [];
  final List<String> _initialFolders = [];
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _loadSteamGames();
  }

  Future<void> _loadSteamGames() async {
    setState(() {
      _loadingSteam = true;
      _error = null;
    });
    try {
      final games = await widget.appState.discoverSteamGames();
      if (mounted) {
        setState(() {
          _steamGames = games;
          _loadingSteam = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loadingSteam = false;
          _error = 'Steam discovery failed: $e';
        });
      }
    }
  }

  Future<void> _pickInitialFiles() async {
    final files = await FilePicker.pickFiles();
    if (files.isEmpty) return;
    setState(() {
      for (final f in files) {
        if (f.path != null && !_initialFiles.contains(f.path)) {
          _initialFiles.add(f.path!);
        }
      }
    });
  }

  Future<void> _submit() async {
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      if (_tabController.index == 0) {
        final selected = _selectedSteamGame;
        if (selected == null) {
          setState(() {
            _error = 'Select a Steam game first.';
            _submitting = false;
          });
          return;
        }
        await widget.appState.addSteamGame(
          selected,
          initialFilePaths: _initialFiles,
        );
      } else {
        final name = _nameController.text.trim();
        if (name.isEmpty) {
          setState(() {
            _error = 'Game name is required.';
            _submitting = false;
          });
          return;
        }
        final excludes = _excludeController.text
            .split(',')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();
        await widget.appState.addManualGame(
          name: name,
          provider: _manualProvider,
          platform: _manualPlatform,
          installDir: _installDirController.text,
          executablePath: _exeController.text,
          coverImagePath: _coverImagePath,
          initialFilePaths: _initialFiles,
          initialFolderPaths: _initialFolders,
          initialExcludePatterns: excludes,
        );
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _submitting = false;
        });
      }
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    _nameController.dispose();
    _installDirController.dispose();
    _exeController.dispose();
    _excludeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      child: SizedBox(
        width: 720,
        height: 580,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 0),
              child: Row(
                children: [
                  const Text(
                    'Add Game & Initialize Repository',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: _submitting ? null : () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            TabBar(
              controller: _tabController,
              tabs: const [
                Tab(text: 'Steam Discovery'),
                Tab(text: 'Manual Entry'),
              ],
            ),
            Expanded(
              child: TabBarView(
                controller: _tabController,
                children: [
                  _buildSteamTab(),
                  _buildManualTab(),
                ],
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        'Initial Tracked Files (${_initialFiles.length})',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Optional — you can also add files later',
                        style: TextStyle(
                          fontSize: 11,
                          color: Colors.grey.shade400,
                        ),
                      ),
                      const Spacer(),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.attach_file, size: 16),
                        label: const Text('Select Files'),
                        onPressed: _submitting ? null : _pickInitialFiles,
                      ),
                    ],
                  ),
                  if (_initialFiles.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: _initialFiles
                          .map((path) => InputChip(
                                label: Text(
                                  path,
                                  style: const TextStyle(fontSize: 11),
                                ),
                                onDeleted: () => setState(
                                  () => _initialFiles.remove(path),
                                ),
                              ))
                          .toList(),
                    ),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _error!,
                      style: const TextStyle(
                        color: AppTheme.statusError,
                        fontSize: 12,
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed:
                            _submitting ? null : () => Navigator.pop(context),
                        child: const Text('Cancel'),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.icon(
                        icon: _submitting
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.add_circle_outline, size: 18),
                        label: const Text('Add Game & Create Repo'),
                        onPressed: _submitting ? null : _submit,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSteamTab() {
    if (_loadingSteam) {
      return const Center(child: CircularProgressIndicator());
    }

    final filtered = _steamGames.where((g) {
      if (_steamFilter.isEmpty) return true;
      final q = _steamFilter.toLowerCase();
      return g.name.toLowerCase().contains(q) || g.appId.contains(q);
    }).toList();

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search, size: 18),
                    hintText: 'Filter discovered Steam games by name or AppID...',
                  ),
                  onChanged: (v) => setState(() => _steamFilter = v),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                icon: const Icon(Icons.refresh),
                tooltip: 'Rescan Steam Libraries',
                onPressed: _loadSteamGames,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Expanded(
            child: filtered.isEmpty
                ? Center(
                    child: Text(
                      'No Steam games found. You can use Manual Entry.',
                      style: TextStyle(color: Colors.grey.shade400),
                    ),
                  )
                : ListView.separated(
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final g = filtered[index];
                      final isSelected = _selectedSteamGame?.appId == g.appId;
                      return ListTile(
                        dense: true,
                        selected: isSelected,
                        selectedTileColor:
                            AppTheme.accentPrimary.withValues(alpha: 0.16),
                        title: Text(
                          g.name,
                          style: const TextStyle(fontWeight: FontWeight.w500),
                        ),
                        subtitle: Text(
                          'AppID: ${g.appId} • ${g.installDir}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11),
                        ),
                        trailing: Text(
                          g.stateDescription,
                          style: TextStyle(
                            fontSize: 11,
                            color: g.isFullyInstalled
                                ? AppTheme.statusClean
                                : AppTheme.statusPending,
                          ),
                        ),
                        onTap: () => setState(() => _selectedSteamGame = g),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildManualTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                flex: 3,
                child: TextField(
                  controller: _nameController,
                  decoration: const InputDecoration(
                    labelText: 'Game / Entry Name *',
                    hintText: 'e.g. Hollow Knight, Super Metroid ROMs',
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: DropdownButtonFormField<GameProviderType>(
                  initialValue: _manualProvider,
                  decoration: const InputDecoration(labelText: 'Source'),
                  items: GameProviderType.values
                      .where((p) => p != GameProviderType.steam)
                      .map((p) => DropdownMenuItem(
                            value: p,
                            child: Text(p.displayName),
                          ))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => _manualProvider = v);
                  },
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: DropdownButtonFormField<GamePlatform>(
                  initialValue: _manualPlatform,
                  decoration: const InputDecoration(labelText: 'Platform'),
                  items: GamePlatform.values
                      .map((pl) => DropdownMenuItem(
                            value: pl,
                            child: Text(pl.displayName),
                          ))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => _manualPlatform = v);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _installDirController,
                  decoration: const InputDecoration(
                    labelText: 'Installation / ROM Directory (Optional)',
                    hintText: r'C:\Games\Hollow Knight or ~/ROMs/SNES',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: () async {
                  final dir = await pickDirectoryPath();
                  if (dir != null) {
                    setState(() {
                      _installDirController.text = dir;
                    });
                  }
                },
                child: const Text('Browse'),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                icon: const Icon(Icons.create_new_folder_outlined, size: 16),
                label: const Text('Track Folder'),
                onPressed: () async {
                  final dir = await pickDirectoryPath();
                  if (dir != null && !_initialFolders.contains(dir)) {
                    setState(() => _initialFolders.add(dir));
                  }
                },
              ),
            ],
          ),
          if (_initialFolders.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: _initialFolders
                  .map((dir) => InputChip(
                        avatar: const Icon(Icons.folder, size: 14),
                        label: Text(dir, style: const TextStyle(fontSize: 11)),
                        onDeleted: () =>
                            setState(() => _initialFolders.remove(dir)),
                      ))
                  .toList(),
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            controller: _excludeController,
            decoration: const InputDecoration(
              labelText: 'Initial Exclusion Patterns (Optional, comma-separated)',
              hintText: '*.tmp, *.bak, cache/, logs/',
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _exeController,
                  decoration: const InputDecoration(
                    labelText: 'Executable Path (Optional)',
                    hintText: r'C:\Games\Hollow Knight\hollow_knight.exe',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: () async {
                  final files = await FilePicker.pickFiles(
                    type: FileType.custom,
                    allowedExtensions: ['exe', 'bat', 'cmd', 'app', 'sh'],
                  );
                  if (files.isNotEmpty && files.first.path != null) {
                    _exeController.text = files.first.path!;
                  }
                },
                child: const Text('Browse'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              OutlinedButton.icon(
                icon: const Icon(Icons.image_outlined, size: 16),
                label: Text(
                  _coverImagePath == null
                      ? 'Select Cover Thumbnail (Optional)'
                      : 'Change Thumbnail',
                ),
                onPressed: () async {
                  final files = await FilePicker.pickFiles(type: FileType.image);
                  if (files.isNotEmpty && files.first.path != null) {
                    setState(() => _coverImagePath = files.first.path);
                  }
                },
              ),
              if (_coverImagePath != null) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _coverImagePath!,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11, color: AppTheme.textMuted),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
