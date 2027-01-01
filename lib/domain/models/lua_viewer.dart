import 'package:flutter/widgets.dart';

/// Metadata describing a discovered `.lua` snapshot viewer script.
class LuaViewerScript {
  final String path;
  final String fileName;
  final String displayName;
  final List<String> viewerKeys;
  final String? description;

  const LuaViewerScript({
    required this.path,
    required this.fileName,
    required this.displayName,
    this.viewerKeys = const [],
    this.description,
  });

  /// Returns `true` if this script supports any of the given candidate keys
  /// (case-insensitive substring/exact match for hashes and Steam IDs).
  bool matchesAnyKey(Iterable<String> candidateKeys) {
    final normalizedScriptKeys =
        viewerKeys.map((k) => k.trim().toLowerCase()).where((k) => k.isNotEmpty).toSet();
    final lowerName = fileName.toLowerCase();

    for (final raw in candidateKeys) {
      final candidate = raw.trim().toLowerCase();
      if (candidate.isEmpty) continue;

      if (normalizedScriptKeys.contains(candidate)) return true;

      // Support short hash prefix matching (e.g. script declares 12-char hash
      // or filename contains `<slug>-<hash>.lua`).
      final bareCandidate = candidate.contains(':')
          ? candidate.split(':').last
          : candidate;
      if (bareCandidate.length >= 6) {
        if (normalizedScriptKeys.any(
          (sk) => sk == bareCandidate || sk.endsWith(':$bareCandidate'),
        )) {
          return true;
        }
        if (lowerName.contains(bareCandidate)) return true;
      }
    }
    return false;
  }
}

class LuaViewerLink {
  final String label;
  final String url;

  const LuaViewerLink({
    required this.label,
    required this.url,
  });
}

/// Input passed to either a Dart or Lua snapshot previewer script.
class SnapshotViewerInput {
  final String gameName;
  final String viewerKey;
  final String snapshotId;
  final String? primaryFileName;
  final String? primaryFilePath; // immutable object-store blob path or file path
  final List<int>? primaryFileBytes;
  final String? primaryFileText;
  final List<Map<String, dynamic>> files;

  const SnapshotViewerInput({
    required this.gameName,
    required this.viewerKey,
    required this.snapshotId,
    this.primaryFileName,
    this.primaryFilePath,
    this.primaryFileBytes,
    this.primaryFileText,
    this.files = const [],
  });
}

/// Structured preview data returned by a `.lua` or Dart snapshot viewer.
class LuaViewerResult {
  final String scriptFileName;
  final String matchedKey;
  final String? title;
  final String? subtitle;
  final String? summary;
  final String? thumbnailPath; // external image OR resolved snapshot blob path
  final String? previewFile; // optional tracked fileName inside the snapshot
  final List<String> icons;
  final Map<String, String> details;
  final List<LuaViewerLink> links;

  /// Optional declarative Flutter-style widget tree returned by Lua/JSON
  /// scripts (e.g. `{ "type": "Card", "child": { ... } }`).
  final Map<String, dynamic>? widgetTree;

  /// Optional native Flutter [Widget] returned directly by compiled Dart
  /// previewers.
  final Widget? customWidget;

  final String engineUsed; // 'lua', 'builtin-lua-table', or 'dart'

  const LuaViewerResult({
    required this.scriptFileName,
    required this.matchedKey,
    this.title,
    this.subtitle,
    this.summary,
    this.thumbnailPath,
    this.previewFile,
    this.icons = const [],
    this.details = const {},
    this.links = const [],
    this.widgetTree,
    this.customWidget,
    required this.engineUsed,
  });
}
