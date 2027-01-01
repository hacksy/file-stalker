import 'dart:convert';

/// Where a game entry originates from.
///
/// Providers are strictly discovery/metadata sources and must never
/// define how file versioning works.
enum GameProviderType {
  steam('steam', 'Steam'),
  gog('gog', 'GOG'),
  epic('epic', 'Epic Games'),
  itch('itch', 'itch.io'),
  emulator('emulator', 'Emulator / ROMs'),
  standalone('standalone', 'Standalone PC'),
  manual('manual', 'Manual'),
  other('other', 'Other');

  final String id;
  final String displayName;

  const GameProviderType(this.id, this.displayName);

  static GameProviderType fromId(String id) {
    return GameProviderType.values.firstWhere(
      (e) => e.id == id,
      orElse: () => GameProviderType.other,
    );
  }
}

enum GamePlatform {
  windows('windows', 'Windows'),
  macos('macos', 'macOS'),
  linux('linux', 'Linux'),
  android('android', 'Android'),
  other('other', 'Other');

  final String id;
  final String displayName;

  const GamePlatform(this.id, this.displayName);

  static GamePlatform fromId(String id) {
    return GamePlatform.values.firstWhere(
      (e) => e.id == id,
      orElse: () => GamePlatform.other,
    );
  }
}

enum RepositoryStatus {
  none('none', 'No Repository'),
  initialized('initialized', 'Clean'),
  pendingChanges('pending_changes', 'Pending Changes'),
  error('error', 'Error');

  final String id;
  final String displayName;

  const RepositoryStatus(this.id, this.displayName);

  static RepositoryStatus fromId(String id) {
    return RepositoryStatus.values.firstWhere(
      (e) => e.id == id,
      orElse: () => RepositoryStatus.none,
    );
  }
}

/// Represents a game managed in the user's personal Game Library.
class Game {
  final String id;
  final String name;
  final String? coverImagePath;
  final GameProviderType provider;
  final String providerId;
  final String? viewerKey;
  final String? installDir;
  final String? executablePath;
  final GamePlatform platform;
  final RepositoryStatus repositoryStatus;
  final bool compressBlobs;
  final List<String> tags;
  final DateTime? lastSnapshotAt;
  final DateTime createdAt;

  const Game({
    required this.id,
    required this.name,
    this.coverImagePath,
    required this.provider,
    required this.providerId,
    this.viewerKey,
    this.installDir,
    this.executablePath,
    this.platform = GamePlatform.windows,
    this.repositoryStatus = RepositoryStatus.none,
    this.compressBlobs = true,
    this.tags = const [],
    this.lastSnapshotAt,
    required this.createdAt,
  });

  Game copyWith({
    String? id,
    String? name,
    String? coverImagePath,
    bool clearCoverImage = false,
    GameProviderType? provider,
    String? providerId,
    String? viewerKey,
    bool clearViewerKey = false,
    String? installDir,
    bool clearInstallDir = false,
    String? executablePath,
    bool clearExecutablePath = false,
    GamePlatform? platform,
    RepositoryStatus? repositoryStatus,
    bool? compressBlobs,
    List<String>? tags,
    DateTime? lastSnapshotAt,
    bool clearLastSnapshotAt = false,
    DateTime? createdAt,
  }) {
    return Game(
      id: id ?? this.id,
      name: name ?? this.name,
      coverImagePath:
          clearCoverImage ? null : (coverImagePath ?? this.coverImagePath),
      provider: provider ?? this.provider,
      providerId: providerId ?? this.providerId,
      viewerKey: clearViewerKey ? null : (viewerKey ?? this.viewerKey),
      installDir: clearInstallDir ? null : (installDir ?? this.installDir),
      executablePath:
          clearExecutablePath ? null : (executablePath ?? this.executablePath),
      platform: platform ?? this.platform,
      repositoryStatus: repositoryStatus ?? this.repositoryStatus,
      compressBlobs: compressBlobs ?? this.compressBlobs,
      tags: tags ?? this.tags,
      lastSnapshotAt:
          clearLastSnapshotAt ? null : (lastSnapshotAt ?? this.lastSnapshotAt),
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'cover_image_path': coverImagePath,
        'provider': provider.id,
        'provider_id': providerId,
        'viewer_key': viewerKey,
        'install_dir': installDir,
        'executable_path': executablePath,
        'platform': platform.id,
        'repository_status': repositoryStatus.id,
        'compress_blobs': compressBlobs ? 1 : 0,
        'tags': jsonEncode(tags),
        'last_snapshot_at': lastSnapshotAt?.toUtc().toIso8601String(),
        'created_at': createdAt.toUtc().toIso8601String(),
      };

  factory Game.fromMap(Map<String, dynamic> map) {
    List<String> parsedTags = const [];
    final rawTags = map['tags'] as String?;
    if (rawTags != null && rawTags.isNotEmpty) {
      final decoded = jsonDecode(rawTags);
      if (decoded is List) {
        parsedTags = decoded.map((e) => e.toString()).toList();
      }
    }
    return Game(
      id: map['id'] as String,
      name: map['name'] as String,
      coverImagePath: map['cover_image_path'] as String?,
      provider: GameProviderType.fromId(map['provider'] as String),
      providerId: map['provider_id'] as String,
      viewerKey: map['viewer_key'] as String?,
      installDir: map['install_dir'] as String?,
      executablePath: map['executable_path'] as String?,
      platform: GamePlatform.fromId(map['platform'] as String),
      repositoryStatus:
          RepositoryStatus.fromId(map['repository_status'] as String),
      compressBlobs: ((map['compress_blobs'] as int?) ?? 1) == 1,
      tags: parsedTags,
      lastSnapshotAt: map['last_snapshot_at'] != null
          ? DateTime.parse(map['last_snapshot_at'] as String).toUtc()
          : null,
      createdAt: DateTime.parse(map['created_at'] as String).toUtc(),
    );
  }
}
