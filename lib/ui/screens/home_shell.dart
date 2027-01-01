import 'package:flutter/material.dart';

import '../../services/app_state.dart';
import '../theme/app_theme.dart';
import 'history_screen.dart';
import 'library_screen.dart';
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
          TrackingScreen(appState: widget.appState),
          SettingsScreen(appState: widget.appState),
        ];

        final selectedGame = widget.appState.selectedGame;
        final selectedRepo = widget.appState.selectedRepository;

        return Scaffold(
          body: Row(
            children: [
              NavigationRail(
                backgroundColor: AppTheme.bgSurface,
                selectedIndex: _selectedIndex,
                onDestinationSelected: (i) => setState(() => _selectedIndex = i),
                labelType: NavigationRailLabelType.all,
                leading: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 14),
                  child: Icon(
                    Icons.shield_outlined,
                    size: 28,
                    color: AppTheme.accentPrimary,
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
                    icon: Icon(Icons.track_changes_outlined),
                    selectedIcon: Icon(Icons.track_changes),
                    label: Text('Tracking'),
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
                        height: 34,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        color: AppTheme.bgElevated,
                        child: Row(
                          children: [
                            Text(
                              'Active Game: ${selectedGame.name}',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (selectedRepo != null) ...[
                              const SizedBox(width: 12),
                              Text(
                                'Branch: ${selectedRepo.currentBranch}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.accentSecondary,
                                ),
                              ),
                            ],
                            const Spacer(),
                            if (widget.appState.hasPendingChanges)
                              const Text(
                                'Pending Changes',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: AppTheme.statusPending,
                                ),
                              ),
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
}
