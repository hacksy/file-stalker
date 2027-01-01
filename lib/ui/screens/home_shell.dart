import 'package:material_ui/material_ui.dart';

import '../../services/app_state.dart';
import '../theme/app_theme.dart';
import 'gallery_screen.dart';
import 'history_screen.dart';
import 'library_screen.dart';
import 'patterns_screen.dart';
import 'plugins_screen.dart';
import 'settings_screen.dart';
import 'tracking_screen.dart';

class HomeShell extends StatefulWidget {
  final AppState appState;

  const HomeShell({super.key, required this.appState});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _selectedIndex = 0;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.appState,
      builder: (context, _) {
        if (!widget.appState.isInitialized) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }

        final pages = [
          LibraryScreen(appState: widget.appState),
          HistoryScreen(appState: widget.appState),
          GalleryScreen(appState: widget.appState),
          TrackingScreen(appState: widget.appState),
          PatternsScreen(appState: widget.appState),
          PluginsScreen(appState: widget.appState),
          SettingsScreen(appState: widget.appState),
        ];

        final selectedGame = widget.appState.selectedGame;
        final selectedRepo = widget.appState.selectedRepository;
        final activeBranch = selectedRepo != null
            ? widget.appState.branches
                .where((b) => b.name == selectedRepo.currentBranch)
                .firstOrNull
            : null;

        return Scaffold(
          body: Row(
            children: [
              NavigationRail(
                backgroundColor: AppTheme.bgSurface,
                selectedIndex: _selectedIndex,
                onDestinationSelected: (i) => setState(() => _selectedIndex = i),
                labelType: NavigationRailLabelType.all,
                leading: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: AppTheme.accentPrimary.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: AppTheme.accentPrimary.withValues(alpha: 0.6),
                      ),
                    ),
                    alignment: Alignment.center,
                    child: const Icon(
                      Icons.shield_outlined,
                      size: 22,
                      color: AppTheme.accentPrimary,
                    ),
                  ),
                ),
                destinations: const [
                  NavigationRailDestination(
                    icon: Icon(Icons.grid_view_outlined),
                    selectedIcon: Icon(Icons.grid_view),
                    label: Text('Library'),
                  ),
                  NavigationRailDestination(
                    icon: Icon(Icons.account_tree_outlined),
                    selectedIcon: Icon(Icons.account_tree),
                    label: Text('History'),
                  ),
                  NavigationRailDestination(
                    icon: Icon(Icons.photo_library_outlined),
                    selectedIcon: Icon(Icons.photo_library),
                    label: Text('Gallery'),
                  ),
                  NavigationRailDestination(
                    icon: Icon(Icons.track_changes_outlined),
                    selectedIcon: Icon(Icons.track_changes),
                    label: Text('Tracking'),
                  ),
                  NavigationRailDestination(
                    icon: Icon(Icons.radar_outlined),
                    selectedIcon: Icon(Icons.radar),
                    label: Text('Patterns'),
                  ),
                  NavigationRailDestination(
                    icon: Icon(Icons.extension_outlined),
                    selectedIcon: Icon(Icons.extension),
                    label: Text('Plugins'),
                  ),
                  NavigationRailDestination(
                    icon: Icon(Icons.settings_outlined),
                    selectedIcon: Icon(Icons.settings),
                    label: Text('Settings'),
                  ),
                ],
              ),
              const VerticalDivider(width: 1),
              Expanded(
                child: Column(
                  children: [
                    if (selectedGame != null)
                      Container(
                        height: 40,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        decoration: const BoxDecoration(
                          color: AppTheme.bgElevated,
                          border: Border(
                            bottom: BorderSide(color: AppTheme.borderSubtle),
                          ),
                        ),
                        child: Row(
                          children: [
                            Text(
                              'Active Game: ${selectedGame.name}',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.textPrimary,
                              ),
                            ),
                            const SizedBox(width: 8),
                            _StatusPill(
                              selectedGame.provider.displayName,
                              AppTheme.accentPrimary,
                            ),
                            if (selectedRepo != null) ...[
                              const SizedBox(width: 8),
                              _StatusPill(
                                'Branch: ${selectedRepo.currentBranch}',
                                AppTheme.statusClean,
                              ),
                              if (activeBranch?.targetDir != null) ...[
                                const SizedBox(width: 10),
                                Flexible(
                                  child: Text(
                                    'Dir: ${activeBranch!.targetDir!}',
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontFamily: 'monospace',
                                      color: AppTheme.textMuted,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                            const Spacer(),
                            _StatusPill(
                              'DB: ${_formatBytes(widget.appState.databaseSizeBytes)}',
                              AppTheme.textSecondary,
                            ),
                            const SizedBox(width: 8),
                            _StatusPill(
                              'Min Interval: ${widget.appState.autoSnapshotDebounceSeconds}s',
                              AppTheme.accentSecondary,
                            ),
                            if (widget.appState.hasPendingChanges) ...[
                              const SizedBox(width: 8),
                              const _StatusPill(
                                'Pending Changes',
                                AppTheme.statusPending,
                              ),
                            ],
                          ],
                        ),
                      ),
                    Expanded(child: pages[_selectedIndex]),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }
}

class _StatusPill extends StatelessWidget {
  final String label;
  final Color color;

  const _StatusPill(this.label, this.color);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.7)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}
