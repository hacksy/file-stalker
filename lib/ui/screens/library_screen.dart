import 'package:material_ui/material_ui.dart';

import '../../services/app_state.dart';
import '../../services/directory_picker_helper.dart';
import '../../services/save_database_importer_service.dart';
import '../widgets/add_game_dialog.dart';
import '../widgets/game_card.dart';
import 'game_details_screen.dart';

class LibraryScreen extends StatefulWidget {
  final AppState appState;

  const LibraryScreen({super.key, required this.appState});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  String _search = '';
  String? _selectedTag;

  Future<void> _openAddGameDialog() async {
    await showDialog<bool>(
      context: context,
      builder: (_) => AddGameDialog(appState: widget.appState),
    );
  }

  Future<void> _importSaveDatabase() async {
    final rootDir = await pickDirectoryPath(
      dialogTitle: 'Select Save Files Database Root (<System>/<Game>/...)',
    );
    if (rootDir == null || !mounted) return;

    final discovered = await widget.appState.scanSaveDatabase(rootDir);
    if (!mounted) return;
    if (discovered.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No <System>/<Game> save folders found in that directory.'),
        ),
      );
      return;
    }

    final systems = discovered.map((e) => e.systemName).toSet().toList()..sort();
    final selectedSystems = Set<String>.from(systems);
    var branchPerType = true;
    final tagsCtrl = TextEditingController();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(
            'Import Save Database (${discovered.length} games, ${systems.length} systems)',
          ),
          content: SizedBox(
            width: 520,
            height: 380,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Branch per save type (.sav, .srm, .flash)'),
                  value: branchPerType,
                  onChanged: (v) => setDialogState(() => branchPerType = v),
                ),
                TextField(
                  controller: tagsCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Custom tags to add (optional, comma-separated)',
                    hintText: 'archive, imported, backup',
                  ),
                ),
                const SizedBox(height: 10),
                const Text(
                  'Systems to import:',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Expanded(
                  child: ListView(
                    children: systems.map((sys) {
                      final count =
                          discovered.where((g) => g.systemName == sys).length;
                      return CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text('$sys ($count)'),
                        value: selectedSystems.contains(sys),
                        onChanged: (v) {
                          setDialogState(() {
                            if (v == true) {
                              selectedSystems.add(sys);
                            } else {
                              selectedSystems.remove(sys);
                            }
                          });
                        },
                      );
                    }).toList(),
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
              onPressed: selectedSystems.isEmpty
                  ? null
                  : () => Navigator.pop(ctx, true),
              child: const Text('Import Selected'),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true) return;
    final extraTags = tagsCtrl.text
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    final result = await widget.appState.importSaveDatabase(
      discovered,
      options: DatabaseImportOptions(
        branchPerSaveType: branchPerType,
        extraTags: extraTags,
        author: widget.appState.authorName,
        onlySystems: selectedSystems,
      ),
    );

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Imported ${result.importedGames} game(s) and ${result.importedSnapshots} snapshot(s) (${result.skippedGames} skipped).',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final allTags = widget.appState.games
        .expand((g) => g.tags)
        .toSet()
        .toList()
      ..sort();

    final games = widget.appState.games.where((g) {
      if (_selectedTag != null && !g.tags.contains(_selectedTag)) {
        return false;
      }
      if (_search.isEmpty) return true;
      final q = _search.toLowerCase();
      return g.name.toLowerCase().contains(q) ||
          g.tags.any((t) => '#$t'.toLowerCase().contains(q));
    }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
          child: Row(
            children: [
              const Text(
                'Game Library',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 260),
                    child: TextField(
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search, size: 18),
                        hintText: 'Search...',
                      ),
                      onChanged: (v) => setState(() => _search = v),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                icon: const Icon(Icons.folder_copy_outlined, size: 18),
                label: const Text('Import DB'),
                onPressed: _importSaveDatabase,
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Add Game'),
                onPressed: _openAddGameDialog,
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        if (allTags.isNotEmpty)
          SizedBox(
            height: 44,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: FilterChip(
                    label: const Text('All', style: TextStyle(fontSize: 11)),
                    selected: _selectedTag == null,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => setState(() => _selectedTag = null),
                  ),
                ),
                for (final tag in allTags)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: FilterChip(
                      label: Text('#$tag', style: const TextStyle(fontSize: 11)),
                      selected: _selectedTag == tag,
                      visualDensity: VisualDensity.compact,
                      onSelected: (selected) => setState(
                        () => _selectedTag = selected ? tag : null,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        Expanded(
          child: games.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.videogame_asset_outlined,
                        size: 56,
                        color: Colors.grey.shade600,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        widget.appState.games.isEmpty
                            ? 'No games in your library yet.'
                            : 'No games match "$_search".',
                        style: TextStyle(
                          fontSize: 15,
                          color: Colors.grey.shade400,
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (widget.appState.games.isEmpty)
                        FilledButton.icon(
                          icon: const Icon(Icons.add),
                          label: const Text('Add Steam or Manual Game'),
                          onPressed: _openAddGameDialog,
                        ),
                    ],
                  ),
                )
              : GridView.builder(
                  padding: const EdgeInsets.all(20),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 230,
                    childAspectRatio: 0.72,
                    crossAxisSpacing: 16,
                    mainAxisSpacing: 16,
                  ),
                  itemCount: games.length,
                  itemBuilder: (context, index) {
                    final game = games[index];
                    final isSelected =
                        widget.appState.selectedGame?.id == game.id;
                    return GameCard(
                      game: game,
                      isSelected: isSelected,
                      onTap: () => widget.appState.selectGame(game),
                      onOpenDetails: () async {
                        await widget.appState.selectGame(game);
                        if (!context.mounted) return;
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => GameDetailsScreen(
                              appState: widget.appState,
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
        ),
      ],
    );
  }
}
