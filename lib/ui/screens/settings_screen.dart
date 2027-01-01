import 'package:material_ui/material_ui.dart';

import '../../services/app_state.dart';
import '../theme/app_theme.dart';

class SettingsScreen extends StatefulWidget {
  final AppState appState;

  const SettingsScreen({super.key, required this.appState});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _authorController;
  late final TextEditingController _debounceController;
  String? _integrityStatus;

  @override
  void initState() {
    super.initState();
    _authorController = TextEditingController(text: widget.appState.authorName);
    _debounceController = TextEditingController(
      text: widget.appState.autoSnapshotDebounceSeconds.toString(),
    );
  }

  @override
  void dispose() {
    _authorController.dispose();
    _debounceController.dispose();
    super.dispose();
  }

  Future<void> _verifyIntegrity() async {
    final report = await widget.appState.verifySelectedRepositoryIntegrity();
    if (!mounted) return;
    if (report == null) {
      setState(() => _integrityStatus = 'No repository selected.');
      return;
    }
    setState(() {
      _integrityStatus = report.isValid
          ? 'OK: Verified ${report.totalUniqueObjects} unique objects across ${report.totalSnapshots} snapshots.'
          : 'ERROR: ${report.missingOrCorruptHashes.length} missing or corrupt object(s)!';
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Text(
          'Settings',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Versioning & Auto-Snapshot',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _authorController,
                  decoration: const InputDecoration(
                    labelText: 'Default Snapshot Author',
                  ),
                  onSubmitted: (v) =>
                      widget.appState.updateSettings(newAuthor: v),
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Enable Automatic Snapshots'),
                  subtitle: const Text(
                    'Automatically create a snapshot after tracked files stabilize',
                  ),
                  value: widget.appState.autoSnapshotEnabled,
                  onChanged: (v) {
                    widget.appState.updateSettings(newAutoSnapshotEnabled: v);
                  },
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    SizedBox(
                      width: 240,
                      child: TextField(
                        controller: _debounceController,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Min Interval / Debounce (seconds)',
                          helperText: 'Default: 10 seconds between auto-snapshots',
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    FilledButton(
                      onPressed: () {
                        final secs = int.tryParse(_debounceController.text);
                        widget.appState.updateSettings(
                          newAuthor: _authorController.text,
                          newDebounceSeconds: secs,
                        );
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Settings saved.')),
                        );
                      },
                      child: const Text('Save Settings'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Desktop Background & System Tray',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Track Windows Registry keys only for active game'),
                  subtitle: const Text(
                    'On by default to avoid watching many registry keys simultaneously (Windows only)',
                  ),
                  value: widget.appState.trackRegistryOnlyWhenActiveGame,
                  onChanged: (v) {
                    widget.appState.updateSettings(
                      newTrackRegistryOnlyWhenActiveGame: v,
                    );
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Auto-select currently running Steam game'),
                  subtitle: const Text(
                    'Off by default. Reads HKCU\\Software\\Valve\\Steam\\RunningAppID (Windows only)',
                  ),
                  value: widget.appState.followRunningSteamGame,
                  onChanged: (v) {
                    widget.appState.updateSettings(
                      newFollowRunningSteamGame: v,
                    );
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Keep running in background when closed'),
                  subtitle: const Text(
                    'On Windows, macOS, and Linux, closing the window hides it to the system tray so file tracking continues',
                  ),
                  value: widget.appState.runInBackgroundOnClose,
                  onChanged: (v) {
                    widget.appState.updateSettings(
                      newRunInBackgroundOnClose: v,
                    );
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Minimize to System Tray instead of Taskbar/Dock'),
                  subtitle: const Text(
                    'When disabled, minimizing keeps the app in the taskbar/dock while tracking continues',
                  ),
                  value: widget.appState.minimizeToTray,
                  onChanged: (v) {
                    widget.appState.updateSettings(newMinimizeToTray: v);
                  },
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Storage & Repository Integrity',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                SelectableText(
                  'Application Data Directory: ${widget.appState.appDataDir.path}',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12,
                    color: Colors.grey.shade300,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      icon: const Icon(Icons.verified_user_outlined, size: 18),
                      label: const Text('Verify Integrity'),
                      onPressed: _verifyIntegrity,
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.cleaning_services_outlined, size: 18),
                      label: const Text('Clean Unused Blobs'),
                      onPressed: () async {
                        final removed = await widget.appState.cleanUnusedBlobs();
                        if (!mounted) return;
                        setState(() {
                          _integrityStatus =
                              'Cleaned $removed unreferenced blob(s).';
                        });
                      },
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.compress, size: 18),
                      label: const Text('Compress Blobs (Migrate)'),
                      onPressed: () async {
                        final res = await widget.appState
                            .migrateSelectedRepositoryCompression();
                        if (!mounted || res == null) return;
                        setState(() {
                          _integrityStatus =
                              'Compressed ${res.migratedCount} blob(s), saved ${_fmtBytes(res.bytesSaved)}. Images stayed raw.';
                        });
                      },
                    ),
                  ],
                ),
                if (widget.appState.selectedStorageStats != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    'Storage: ${_fmtBytes(widget.appState.selectedStorageStats!.deduplicatedBytes)} deduplicated '
                    'vs ${_fmtBytes(widget.appState.selectedStorageStats!.totalLogicalBytes)} logical '
                    '(${widget.appState.selectedStorageStats!.savingsPercent.toStringAsFixed(1)}% saved) • '
                    '${widget.appState.selectedStorageStats!.pinnedSnapshots} pinned • '
                    '${widget.appState.selectedStorageStats!.unreferencedObjectCount} unused blob(s)',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ],
                if (_integrityStatus != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    _integrityStatus!,
                    style: TextStyle(
                      fontSize: 12,
                      color: _integrityStatus!.startsWith('ERROR')
                          ? AppTheme.statusError
                          : AppTheme.statusClean,
                    ),
                  ),
                ],
                const Divider(height: 24),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Auto-prune old automatic snapshots (Optional)'),
                  subtitle: Text(
                    'Off by default. Keeps last ${widget.appState.retentionPolicy.keepLastAutoSnapshots} auto-snapshots, '
                    'then 1/day after ${widget.appState.retentionPolicy.thinAfterDays} days. Always keeps manual & pinned snapshots.',
                  ),
                  value: widget.appState.retentionPolicy.enabled,
                  onChanged: (v) {
                    widget.appState.updateRetentionPolicy(
                      widget.appState.retentionPolicy.copyWith(enabled: v),
                    );
                    setState(() {});
                  },
                ),
                if (widget.appState.retentionPolicy.enabled)
                  OutlinedButton.icon(
                    icon: const Icon(Icons.auto_delete_outlined, size: 16),
                    label: const Text('Run Retention Policy Now'),
                    onPressed: () async {
                      final res = await widget.appState.runRetentionPolicyNow();
                      if (!mounted || res == null) return;
                      setState(() {
                        _integrityStatus =
                            'Retention pruned ${res.prunedSnapshots} auto-snapshot(s) and ${res.deletedObjects} unused blob(s).';
                      });
                    },
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  String _fmtBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }
}
