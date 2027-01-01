import 'package:material_ui/material_ui.dart';

import '../../services/app_state.dart';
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

  Future<void> _openAddGameDialog() async {
    await showDialog<bool>(
      context: context,
      builder: (_) => AddGameDialog(appState: widget.appState),
    );
  }

  @override
  Widget build(BuildContext context) {
    final games = widget.appState.games.where((g) {
      if (_search.isEmpty) return true;
      return g.name.toLowerCase().contains(_search.toLowerCase());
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
              const SizedBox(width: 16),
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 300),
                    child: TextField(
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search, size: 18),
                        hintText: 'Search games...',
                      ),
                      onChanged: (v) => setState(() => _search = v),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              FilledButton.icon(
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Add Game'),
                onPressed: _openAddGameDialog,
              ),
            ],
          ),
        ),
        const Divider(height: 1),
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
