import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../domain/models/lua_viewer.dart';
import '../../domain/models/snapshot.dart';
import '../../services/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/preview_widget_renderer.dart';

/// Gallery grid displaying 400x400 snapshot preview cards across the active
/// game's snapshots. Previews are loaded on demand per card.
class GalleryScreen extends StatefulWidget {
  final AppState appState;

  const GalleryScreen({super.key, required this.appState});

  @override
  State<GalleryScreen> createState() => _GalleryScreenState();
}

class _GalleryScreenState extends State<GalleryScreen> {
  final Map<String, LuaViewerResult?> _cache = {};
  final Set<String> _loading = {};

  Future<void> _loadPreview(Snapshot snap) async {
    if (_loading.contains(snap.id)) return;
    setState(() => _loading.add(snap.id));
    try {
      final res = await widget.appState.matchAndRunLuaViewer(snap);
      if (mounted) {
        setState(() => _cache[snap.id] = res);
      }
    } finally {
      if (mounted) {
        setState(() => _loading.remove(snap.id));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final game = widget.appState.selectedGame;
    final snaps = widget.appState.snapshots
        .where((s) => !s.isOrigin)
        .toList()
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));

    if (game == null) {
      return const Center(child: Text('Select a game to view its gallery.'));
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
          child: Row(
            children: [
              Text(
                'Snapshot Gallery — ${game.name}',
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              Text(
                '${snaps.length} snapshots',
                style: const TextStyle(fontSize: 12, color: AppTheme.textMuted),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: snaps.isEmpty
              ? const Center(child: Text('No snapshots yet.'))
              : GridView.builder(
                  padding: const EdgeInsets.all(20),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 340,
                    childAspectRatio: 0.9,
                    crossAxisSpacing: 16,
                    mainAxisSpacing: 16,
                  ),
                  itemCount: snaps.length,
                  itemBuilder: (context, index) {
                    final snap = snaps[index];
                    final res = _cache[snap.id];
                    final isLoading = _loading.contains(snap.id);

                    return Card(
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: Container(
                              color: AppTheme.bgBase,
                              alignment: Alignment.center,
                              padding: const EdgeInsets.all(8),
                              child: res?.customWidget != null
                                  ? res!.customWidget!
                                  : res?.widgetTree != null
                                      ? PreviewWidgetRenderer(
                                          tree: res!.widgetTree!,
                                          snapshotFiles: snap.fileTree
                                              .map((e) => e.toJson())
                                              .toList(),
                                        )
                                      : (res?.thumbnailPath != null &&
                                              File(res!.thumbnailPath!)
                                                  .existsSync())
                                          ? Image.file(
                                              File(res.thumbnailPath!),
                                              fit: BoxFit.contain,
                                            )
                                          : Column(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(
                                                  Icons.preview_outlined,
                                                  size: 36,
                                                  color: Colors.grey.shade600,
                                                ),
                                                const SizedBox(height: 8),
                                                FilledButton.tonal(
                                                  onPressed: isLoading
                                                      ? null
                                                      : () =>
                                                          _loadPreview(snap),
                                                  child: Text(
                                                    isLoading
                                                        ? 'Loading...'
                                                        : 'Load Preview',
                                                  ),
                                                ),
                                              ],
                                            ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(10),
                            child: Row(
                              children: [
                                if (snap.isPinned) ...[
                                  const Icon(
                                    Icons.push_pin,
                                    size: 14,
                                    color: AppTheme.statusPending,
                                  ),
                                  const SizedBox(width: 4),
                                ],
                                Expanded(
                                  child: Text(
                                    snap.message ?? snap.id.substring(0, 8),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  DateFormat.MMMd().format(
                                    snap.timestamp.toLocal(),
                                  ),
                                  style: const TextStyle(
                                    fontSize: 10,
                                    color: AppTheme.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
