import 'game.dart';

/// Defines a single branch inside a [GameProfileEntry] that can track files,
/// Windows Registry keys, or a combination of both.
class GameBranchProfile {
  final String name;
  final String? description;
  final List<String> savePaths;
  final List<String> excludePatterns;
  final List<String> registryKeys;
  final bool isDirectory;
  final List<String> platforms; // empty = default / any platform
  final List<String> architectures; // empty = default / any architecture (x64, arm64, x86)

  const GameBranchProfile({
    required this.name,
    this.description,
    this.savePaths = const [],
    this.excludePatterns = const [],
    this.registryKeys = const [],
    this.isDirectory = true,
    this.platforms = const [],
    this.architectures = const [],
  });

  bool matchesEnvironment({String? osTag, String? architecture}) {
    if (platforms.isNotEmpty && osTag != null) {
      if (!platforms.any((p) => p.toLowerCase() == osTag.toLowerCase())) {
        return false;
      }
    }
    if (architectures.isNotEmpty && architecture != null) {
      if (!architectures
          .any((a) => a.toLowerCase() == architecture.toLowerCase())) {
        return false;
      }
    }
    return true;
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        if (description != null) 'description': description,
        if (savePaths.isNotEmpty) 'savePaths': savePaths,
        if (excludePatterns.isNotEmpty) 'excludePatterns': excludePatterns,
        if (registryKeys.isNotEmpty) 'registryKeys': registryKeys,
        'isDirectory': isDirectory,
        if (platforms.isNotEmpty) 'platforms': platforms,
        if (architectures.isNotEmpty) 'architectures': architectures,
      };

  factory GameBranchProfile.fromJson(Map<String, dynamic> json) {
    List<String> list(String key) =>
        ((json[key] as List?) ?? const []).map((e) => e.toString()).toList();
    return GameBranchProfile(
      name: json['name'] as String,
      description: json['description'] as String?,
      savePaths: list('savePaths'),
      excludePatterns: list('excludePatterns'),
      registryKeys: list('registryKeys'),
      isDirectory: (json['isDirectory'] as bool?) ?? true,
      platforms: list('platforms'),
      architectures: list('architectures'),
    );
  }
}

/// Platform-specific tracking defaults inside a [GameProfileEntry].
class GamePlatformProfile {
  final List<String> savePaths;
  final List<String> excludePatterns;
  final List<String> registryKeys;
  final List<String> architectures; // optional: x64, arm64, x86 (empty = any)
  final List<GameBranchProfile> branches; // optional per-branch files/regedit
  final bool isDirectory;

  const GamePlatformProfile({
    this.savePaths = const [],
    this.excludePatterns = const [],
    this.registryKeys = const [],
    this.architectures = const [],
    this.branches = const [],
    this.isDirectory = true,
  });

  bool matchesArchitecture(String? architecture) {
    if (architectures.isEmpty || architecture == null) return true;
    return architectures
        .any((a) => a.toLowerCase() == architecture.toLowerCase());
  }

  Map<String, dynamic> toJson() => {
        'savePaths': savePaths,
        'excludePatterns': excludePatterns,
        if (registryKeys.isNotEmpty) 'registryKeys': registryKeys,
        if (architectures.isNotEmpty) 'architectures': architectures,
        if (branches.isNotEmpty)
          'branches': branches.map((b) => b.toJson()).toList(),
        'isDirectory': isDirectory,
      };

  factory GamePlatformProfile.fromJson(Map<String, dynamic> json) {
    List<String> list(String key) =>
        ((json[key] as List?) ?? const []).map((e) => e.toString()).toList();
    final rawBranches = (json['branches'] as List?) ?? const [];
    return GamePlatformProfile(
      savePaths: list('savePaths'),
      excludePatterns: list('excludePatterns'),
      registryKeys: list('registryKeys'),
      architectures: list('architectures'),
      branches: rawBranches
          .whereType<Map<String, dynamic>>()
          .map(GameBranchProfile.fromJson)
          .toList(),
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
  final List<String> defaultArchitectures; // optional: x64, arm64, x86 (empty = any)
  final List<GameBranchProfile> branches; // optional cross-platform branch defs
  final Map<String, GamePlatformProfile> platforms;
  final String? notes;

  const GameProfileEntry({
    required this.id,
    required this.name,
    this.steamAppId,
    this.provider = GameProviderType.steam,
    this.tags = const [],
    this.defaultArchitectures = const [],
    this.branches = const [],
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
        if (defaultArchitectures.isNotEmpty)
          'architectures': defaultArchitectures,
        if (branches.isNotEmpty)
          'branches': branches.map((b) => b.toJson()).toList(),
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
    final rawBranches = (json['branches'] as List?) ?? const [];
    return GameProfileEntry(
      id: json['id'] as String,
      name: json['name'] as String,
      steamAppId: json['steamAppId']?.toString(),
      provider: GameProviderType.fromId((json['provider'] as String?) ?? 'other'),
      tags: ((json['tags'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      defaultArchitectures: ((json['architectures'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      branches: rawBranches
          .whereType<Map<String, dynamic>>()
          .map(GameBranchProfile.fromJson)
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
