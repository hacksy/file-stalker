import 'dart:convert';

import 'game.dart';

/// Built-in or user-configurable pattern describing where a game's files or
/// save folder live on a given OS, along with default exclusion rules.
class GamePatternDefinition {
  final String id;
  final String gameName;
  final GameProviderType provider;
  final List<String> platformTags; // 'windows', 'macos', 'linux'
  final String pathTemplate;
  final bool isDirectory;
  final List<String> excludePatterns;
  final String? description;
  final bool isBuiltIn;

  const GamePatternDefinition({
    required this.id,
    required this.gameName,
    this.provider = GameProviderType.other,
    required this.platformTags,
    required this.pathTemplate,
    this.isDirectory = true,
    this.excludePatterns = const [],
    this.description,
    this.isBuiltIn = false,
  });

  bool matchesPlatform(String osName) {
    if (platformTags.isEmpty) return true;
    final lower = osName.toLowerCase();
    return platformTags.any((tag) => tag.toLowerCase() == lower);
  }

  GamePatternDefinition copyWith({
    String? id,
    String? gameName,
    GameProviderType? provider,
    List<String>? platformTags,
    String? pathTemplate,
    bool? isDirectory,
    List<String>? excludePatterns,
    String? description,
    bool? isBuiltIn,
  }) {
    return GamePatternDefinition(
      id: id ?? this.id,
      gameName: gameName ?? this.gameName,
      provider: provider ?? this.provider,
      platformTags: platformTags ?? this.platformTags,
      pathTemplate: pathTemplate ?? this.pathTemplate,
      isDirectory: isDirectory ?? this.isDirectory,
      excludePatterns: excludePatterns ?? this.excludePatterns,
      description: description ?? this.description,
      isBuiltIn: isBuiltIn ?? this.isBuiltIn,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'game_name': gameName,
        'provider': provider.id,
        'platform_tags': jsonEncode(platformTags),
        'path_template': pathTemplate,
        'is_directory': isDirectory ? 1 : 0,
        'exclude_patterns': jsonEncode(excludePatterns),
        'description': description,
        'is_built_in': isBuiltIn ? 1 : 0,
      };

  Map<String, dynamic> toJson() => {
        'id': id,
        'gameName': gameName,
        'provider': provider.id,
        'platformTags': platformTags,
        'pathTemplate': pathTemplate,
        'isDirectory': isDirectory,
        'excludePatterns': excludePatterns,
        'description': description,
        'isBuiltIn': isBuiltIn,
      };

  factory GamePatternDefinition.fromMap(Map<String, dynamic> map) {
    List<String> decodeStringList(String? raw) {
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is List) return decoded.map((e) => e.toString()).toList();
      return const [];
    }

    return GamePatternDefinition(
      id: map['id'] as String,
      gameName: map['game_name'] as String,
      provider: GameProviderType.fromId(map['provider'] as String),
      platformTags: decodeStringList(map['platform_tags'] as String?),
      pathTemplate: map['path_template'] as String,
      isDirectory: (map['is_directory'] as int) == 1,
      excludePatterns: decodeStringList(map['exclude_patterns'] as String?),
      description: map['description'] as String?,
      isBuiltIn: (map['is_built_in'] as int) == 1,
    );
  }

  factory GamePatternDefinition.fromJson(Map<String, dynamic> json) {
    return GamePatternDefinition(
      id: json['id'] as String,
      gameName: json['gameName'] as String,
      provider: GameProviderType.fromId((json['provider'] as String?) ?? 'other'),
      platformTags: ((json['platformTags'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      pathTemplate: json['pathTemplate'] as String,
      isDirectory: (json['isDirectory'] as bool?) ?? true,
      excludePatterns: ((json['excludePatterns'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      description: json['description'] as String?,
      isBuiltIn: (json['isBuiltIn'] as bool?) ?? false,
    );
  }

  /// Built-in seed patterns covering common PC games and emulator ROM/save layouts.
  static List<GamePatternDefinition> get builtInPatterns => const [
        GamePatternDefinition(
          id: 'builtin_elden_ring_win',
          gameName: 'Elden Ring',
          provider: GameProviderType.steam,
          platformTags: ['windows'],
          pathTemplate: r'%APPDATA%\EldenRing',
          isDirectory: true,
          excludePatterns: ['*.bak', '*.tmp', 'GraphicsConfig.xml'],
          description: 'Elden Ring Steam save directory on Windows',
          isBuiltIn: true,
        ),
        GamePatternDefinition(
          id: 'builtin_minecraft_win',
          gameName: 'Minecraft (Java)',
          provider: GameProviderType.standalone,
          platformTags: ['windows'],
          pathTemplate: r'%APPDATA%\.minecraft\saves',
          isDirectory: true,
          excludePatterns: ['session.lock', '*.tmp', 'backups/'],
          description: 'Minecraft Java Edition world saves on Windows',
          isBuiltIn: true,
        ),
        GamePatternDefinition(
          id: 'builtin_minecraft_macos',
          gameName: 'Minecraft (Java)',
          provider: GameProviderType.standalone,
          platformTags: ['macos'],
          pathTemplate: r'$HOME/Library/Application Support/minecraft/saves',
          isDirectory: true,
          excludePatterns: ['session.lock', '*.tmp', 'backups/'],
          description: 'Minecraft Java Edition world saves on macOS',
          isBuiltIn: true,
        ),
        GamePatternDefinition(
          id: 'builtin_minecraft_linux',
          gameName: 'Minecraft (Java)',
          provider: GameProviderType.standalone,
          platformTags: ['linux'],
          pathTemplate: r'$HOME/.minecraft/saves',
          isDirectory: true,
          excludePatterns: ['session.lock', '*.tmp', 'backups/'],
          description: 'Minecraft Java Edition world saves on Linux',
          isBuiltIn: true,
        ),
        GamePatternDefinition(
          id: 'builtin_retroarch_saves_win',
          gameName: 'RetroArch Saves',
          provider: GameProviderType.emulator,
          platformTags: ['windows'],
          pathTemplate: r'%APPDATA%\RetroArch\saves',
          isDirectory: true,
          excludePatterns: ['*.log', '*.tmp'],
          description: 'RetroArch emulator battery/save files on Windows',
          isBuiltIn: true,
        ),
        GamePatternDefinition(
          id: 'builtin_retroarch_saves_macos',
          gameName: 'RetroArch Saves',
          provider: GameProviderType.emulator,
          platformTags: ['macos'],
          pathTemplate: r'$HOME/Documents/RetroArch/saves',
          isDirectory: true,
          excludePatterns: ['*.log', '*.tmp'],
          description: 'RetroArch emulator battery/save files on macOS',
          isBuiltIn: true,
        ),
        GamePatternDefinition(
          id: 'builtin_retroarch_saves_linux',
          gameName: 'RetroArch Saves',
          provider: GameProviderType.emulator,
          platformTags: ['linux'],
          pathTemplate: r'$HOME/.config/retroarch/saves',
          isDirectory: true,
          excludePatterns: ['*.log', '*.tmp'],
          description: 'RetroArch emulator battery/save files on Linux',
          isBuiltIn: true,
        ),
        GamePatternDefinition(
          id: 'builtin_retroarch_saves_android',
          gameName: 'RetroArch Saves',
          provider: GameProviderType.emulator,
          platformTags: ['android'],
          pathTemplate: '/storage/emulated/0/RetroArch/saves',
          isDirectory: true,
          excludePatterns: ['*.log', '*.tmp'],
          description: 'RetroArch emulator battery/save files on Android',
          isBuiltIn: true,
        ),
        GamePatternDefinition(
          id: 'builtin_retroarch_states_win',
          gameName: 'RetroArch Save States',
          provider: GameProviderType.emulator,
          platformTags: ['windows'],
          pathTemplate: r'%APPDATA%\RetroArch\states',
          isDirectory: true,
          excludePatterns: ['*.log', '*.tmp', '*.bak'],
          description: 'RetroArch save states on Windows',
          isBuiltIn: true,
        ),
        GamePatternDefinition(
          id: 'builtin_dolphin_win',
          gameName: 'Dolphin (GameCube / Wii)',
          provider: GameProviderType.emulator,
          platformTags: ['windows'],
          pathTemplate: r'%USERPROFILE%\Documents\Dolphin Emulator\GC',
          isDirectory: true,
          excludePatterns: ['*.log', '*.tmp', '*.bak'],
          description: 'Dolphin GameCube memory cards / GCI saves on Windows',
          isBuiltIn: true,
        ),
        GamePatternDefinition(
          id: 'builtin_dolphin_macos',
          gameName: 'Dolphin (GameCube / Wii)',
          provider: GameProviderType.emulator,
          platformTags: ['macos'],
          pathTemplate: r'$HOME/Library/Application Support/Dolphin/GC',
          isDirectory: true,
          excludePatterns: ['*.log', '*.tmp', '*.bak'],
          description: 'Dolphin GameCube memory cards / GCI saves on macOS',
          isBuiltIn: true,
        ),
        GamePatternDefinition(
          id: 'builtin_dolphin_linux',
          gameName: 'Dolphin (GameCube / Wii)',
          provider: GameProviderType.emulator,
          platformTags: ['linux'],
          pathTemplate: r'$HOME/.local/share/dolphin-emu/GC',
          isDirectory: true,
          excludePatterns: ['*.log', '*.tmp', '*.bak'],
          description: 'Dolphin GameCube memory cards / GCI saves on Linux',
          isBuiltIn: true,
        ),
        GamePatternDefinition(
          id: 'builtin_pcsx2_win',
          gameName: 'PCSX2 (PS2)',
          provider: GameProviderType.emulator,
          platformTags: ['windows'],
          pathTemplate: r'%USERPROFILE%\Documents\PCSX2\memcards',
          isDirectory: true,
          excludePatterns: ['*.log', '*.tmp', '*.bak'],
          description: 'PCSX2 PlayStation 2 memory cards on Windows',
          isBuiltIn: true,
        ),
        GamePatternDefinition(
          id: 'builtin_pcsx2_linux',
          gameName: 'PCSX2 (PS2)',
          provider: GameProviderType.emulator,
          platformTags: ['linux'],
          pathTemplate: r'$HOME/.config/PCSX2/memcards',
          isDirectory: true,
          excludePatterns: ['*.log', '*.tmp', '*.bak'],
          description: 'PCSX2 PlayStation 2 memory cards on Linux',
          isBuiltIn: true,
        ),
        GamePatternDefinition(
          id: 'builtin_duckstation_win',
          gameName: 'DuckStation (PS1)',
          provider: GameProviderType.emulator,
          platformTags: ['windows'],
          pathTemplate: r'%USERPROFILE%\Documents\DuckStation\memcards',
          isDirectory: true,
          excludePatterns: ['*.log', '*.tmp', '*.bak'],
          description: 'DuckStation PlayStation 1 memory cards on Windows',
          isBuiltIn: true,
        ),
        GamePatternDefinition(
          id: 'builtin_duckstation_macos',
          gameName: 'DuckStation (PS1)',
          provider: GameProviderType.emulator,
          platformTags: ['macos'],
          pathTemplate: r'$HOME/Library/Application Support/DuckStation/memcards',
          isDirectory: true,
          excludePatterns: ['*.log', '*.tmp', '*.bak'],
          description: 'DuckStation PlayStation 1 memory cards on macOS',
          isBuiltIn: true,
        ),
        GamePatternDefinition(
          id: 'builtin_ppsspp_win',
          gameName: 'PPSSPP (PSP)',
          provider: GameProviderType.emulator,
          platformTags: ['windows'],
          pathTemplate: r'%USERPROFILE%\Documents\PPSSPP\PSP\SAVEDATA',
          isDirectory: true,
          excludePatterns: ['*.log', '*.tmp', '*.bak'],
          description: 'PPSSPP PSP save data on Windows',
          isBuiltIn: true,
        ),
        GamePatternDefinition(
          id: 'builtin_ppsspp_android',
          gameName: 'PPSSPP (PSP)',
          provider: GameProviderType.emulator,
          platformTags: ['android'],
          pathTemplate: '/storage/emulated/0/PSP/SAVEDATA',
          isDirectory: true,
          excludePatterns: ['*.log', '*.tmp', '*.bak'],
          description: 'PPSSPP PSP save data on Android',
          isBuiltIn: true,
        ),
        GamePatternDefinition(
          id: 'builtin_hollow_knight_win',
          gameName: 'Hollow Knight',
          provider: GameProviderType.steam,
          platformTags: ['windows'],
          pathTemplate:
              r'%USERPROFILE%\AppData\LocalLow\Team Cherry\Hollow Knight',
          isDirectory: true,
          excludePatterns: ['*.log', '*.bak', 'Player.log'],
          description: 'Hollow Knight save files on Windows',
          isBuiltIn: true,
        ),
      ];
}
