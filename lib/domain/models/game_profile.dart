import 'game.dart';

/// Platform-specific tracking defaults inside a [GameProfileEntry].
class GamePlatformProfile {
  final List<String> savePaths;
  final List<String> excludePatterns;
  final List<String> registryKeys;
  final bool isDirectory;

  const GamePlatformProfile({
    this.savePaths = const [],
    this.excludePatterns = const [],
    this.registryKeys = const [],
    this.isDirectory = true,
  });

  Map<String, dynamic> toJson() => {
        'savePaths': savePaths,
        'excludePatterns': excludePatterns,
        if (registryKeys.isNotEmpty) 'registryKeys': registryKeys,
        'isDirectory': isDirectory,
      };

  factory GamePlatformProfile.fromJson(Map<String, dynamic> json) {
    List<String> list(String key) =>
        ((json[key] as List?) ?? const []).map((e) => e.toString()).toList();
    return GamePlatformProfile(
      savePaths: list('savePaths'),
      excludePatterns: list('excludePatterns'),
      registryKeys: list('registryKeys'),
      isDirectory: (json['isDirectory'] as bool?) ?? true,
    );
  }
}

/// Extensible per-game configuration profile stored in the standalone
/// `profiles/game_profiles.json` database (separate from both
/// `database.sqlite` and the Lua/Dart previewer plugin system).
class GameProfileEntry {
  final String id;
  final String name;
  final String? steamAppId;
  final GameProviderType provider;
  final List<String> tags;
  final Map<String, GamePlatformProfile> platforms;
  final String? notes;

  const GameProfileEntry({
    required this.id,
    required this.name,
    this.steamAppId,
    this.provider = GameProviderType.steam,
    this.tags = const [],
    this.platforms = const {},
    this.notes,
  });

  GamePlatformProfile? forPlatform(String osTag) =>
      platforms[osTag.toLowerCase()];

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        if (steamAppId != null) 'steamAppId': steamAppId,
        'provider': provider.id,
        'tags': tags,
        'platforms': platforms.map((k, v) => MapEntry(k, v.toJson())),
        if (notes != null) 'notes': notes,
      };

  factory GameProfileEntry.fromJson(Map<String, dynamic> json) {
    final rawPlatforms = json['platforms'];
    final platforms = <String, GamePlatformProfile>{};
    if (rawPlatforms is Map) {
      rawPlatforms.forEach((k, v) {
        if (v is Map<String, dynamic>) {
          platforms[k.toString().toLowerCase()] =
              GamePlatformProfile.fromJson(v);
        }
      });
    }
    return GameProfileEntry(
      id: json['id'] as String,
      name: json['name'] as String,
      steamAppId: json['steamAppId']?.toString(),
      provider: GameProviderType.fromId((json['provider'] as String?) ?? 'other'),
      tags: ((json['tags'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      platforms: platforms,
      notes: json['notes'] as String?,
    );
  }

  /// Seed profiles shipped with the app; users can extend or override them
  /// directly inside `<appDataDir>/profiles/game_profiles.json`.
  static List<GameProfileEntry> get builtInProfiles => const [
        GameProfileEntry(
          id: 'steam_1245620',
          name: 'Elden Ring',
          steamAppId: '1245620',
          provider: GameProviderType.steam,
          tags: ['steam', 'rpg', 'fromsoftware'],
          platforms: {
            'windows': GamePlatformProfile(
              savePaths: [r'%APPDATA%\EldenRing'],
              excludePatterns: ['*.bak', '*.tmp', 'GraphicsConfig.xml'],
            ),
          },
        ),
        GameProfileEntry(
          id: 'steam_367520',
          name: 'Hollow Knight',
          steamAppId: '367520',
          provider: GameProviderType.steam,
          tags: ['steam', 'metroidvania', 'indie'],
          platforms: {
            'windows': GamePlatformProfile(
              savePaths: [
                r'%USERPROFILE%\AppData\LocalLow\Team Cherry\Hollow Knight',
              ],
              excludePatterns: ['*.log', '*.bak', 'Player.log'],
              registryKeys: [r'HKCU\Software\Team Cherry\Hollow Knight'],
            ),
          },
        ),
        GameProfileEntry(
          id: 'steam_900270',
          name: 'Reventure',
          steamAppId: '900270',
          provider: GameProviderType.steam,
          tags: ['steam', 'indie', 'platformer'],
          platforms: {
            'windows': GamePlatformProfile(
              savePaths: [
                r'%USERPROFILE%\AppData\LocalLow\Pixelatto\Reventure',
              ],
              excludePatterns: ['*.log', 'Player.log'],
              registryKeys: [r'HKCU\Software\Pixelatto\Reventure'],
            ),
          },
        ),
        GameProfileEntry(
          id: 'steam_1091500',
          name: 'Cyberpunk 2077',
          steamAppId: '1091500',
          provider: GameProviderType.steam,
          tags: ['steam', 'rpg'],
          platforms: {
            'windows': GamePlatformProfile(
              savePaths: [
                r'%USERPROFILE%\Saved Games\CD Projekt Red\Cyberpunk 2077',
              ],
              excludePatterns: ['*.tmp'],
            ),
          },
        ),
      ];
}
