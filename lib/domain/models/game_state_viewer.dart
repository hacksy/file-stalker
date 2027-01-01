import 'dart:typed_data';

/// Future integration point for interpreting save files using game-specific
/// format definitions.
///
/// Not implemented in V1; kept independent of the core versioning engine.
abstract class GameStateViewer {
  String get viewerId;
  String get displayName;

  bool canParse(String gameProviderId, String fileName);

  Future<Map<String, dynamic>> parseState(Uint8List fileBytes);
}
