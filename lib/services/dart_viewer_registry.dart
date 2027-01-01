import 'package:path/path.dart' as p;

import '../domain/models/lua_viewer.dart';

/// Function signature for a pure-Dart snapshot previewer.
///
/// Receives the global [SnapshotViewerInput] (primary filename, file path,
/// raw bytes, UTF-8 text content, and full snapshot file list) and returns
/// structured preview metadata (including an optional 400x400 image/screenshot).
typedef DartViewerFn = Future<LuaViewerResult?> Function(
  SnapshotViewerInput input,
);

class DartSnapshotViewer {
  final String id;
  final String displayName;
  final List<String> viewerKeys;
  final DartViewerFn preview;

  const DartSnapshotViewer({
    required this.id,
    required this.displayName,
    this.viewerKeys = const [],
    required this.preview,
  });

  bool matches(String viewerKey, SnapshotViewerInput input) {
    if (viewerKeys.isEmpty) return true; // universal fallback viewer
    final lower = viewerKey.toLowerCase();
    return viewerKeys.any((k) {
      final lk = k.toLowerCase();
      return lk == lower || lower.endsWith(':$lk');
    });
  }
}

/// Registry of built-in and custom Dart snapshot previewers.
class DartViewerRegistry {
  final List<DartSnapshotViewer> _viewers = [];

  DartViewerRegistry() {
    register(screenshotViewer);
  }

  void register(DartSnapshotViewer viewer) {
    _viewers.removeWhere((v) => v.id == viewer.id);
    _viewers.add(viewer);
  }

  List<DartSnapshotViewer> get viewers => List.unmodifiable(_viewers);

  /// Built-in Dart previewer that detects a screenshot or image file inside
  /// the snapshot (e.g., a password screenshot or game state capture) and
  /// displays it directly in the 400x400 preview slot.
  static final DartSnapshotViewer screenshotViewer = DartSnapshotViewer(
    id: 'builtin_screenshot_viewer',
    displayName: 'Image / Screenshot Previewer',
    preview: (input) async {
      const imageExts = {'.png', '.jpg', '.jpeg', '.webp', '.gif', '.bmp'};
      for (final f in input.files) {
        final name = (f['fileName'] as String?) ?? '';
        final objectPath = f['objectPath'] as String?;
        final ext = p.extension(name).toLowerCase();
        if (imageExts.contains(ext) && objectPath != null) {
          return LuaViewerResult(
            scriptFileName: 'builtin_screenshot_viewer.dart',
            matchedKey: input.viewerKey,
            title: name,
            subtitle: 'Snapshot image / screenshot',
            thumbnailPath: objectPath,
            previewFile: name,
            icons: const ['image'],
            details: {
              'File': name,
              'Size': '${f['fileSize'] ?? 0} bytes',
            },
            engineUsed: 'dart',
          );
        }
      }
      return null;
    },
  );

  /// Runs the first matching Dart viewer for [input].
  Future<LuaViewerResult?> runMatching(SnapshotViewerInput input) async {
    // Prefer key-specific viewers before universal fallback viewers.
    final specific = _viewers.where((v) => v.viewerKeys.isNotEmpty);
    for (final v in specific) {
      if (v.matches(input.viewerKey, input)) {
        final res = await v.preview(input);
        if (res != null) return res;
      }
    }
    final universal = _viewers.where((v) => v.viewerKeys.isEmpty);
    for (final v in universal) {
      final res = await v.preview(input);
      if (res != null) return res;
    }
    return null;
  }
}
