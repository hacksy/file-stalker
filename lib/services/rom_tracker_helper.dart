import 'dart:io';

import 'package:path/path.dart' as p;

/// Classification of a file discovered inside an emulator or ROM save folder.
enum RomArtifactKind {
  batterySave('battery_save', 'Battery / SRAM Save'),
  saveState('save_state', 'Save State'),
  config('config', 'Config / Remap'),
  ignored('ignored', 'Temp / Noisy'),
  other('other', 'Other');

  final String id;
  final String displayName;

  const RomArtifactKind(this.id, this.displayName);
}

class RomSaveFile {
  final String path;
  final String fileName;
  final RomArtifactKind kind;
  final String? system;

  const RomSaveFile({
    required this.path,
    required this.fileName,
    required this.kind,
    this.system,
  });
}

class RomSaveGroup {
  final String normalizedTitle;
  final String? system;
  final List<RomSaveFile> batterySaves;
  final List<RomSaveFile> saveStates;
  final List<RomSaveFile> otherFiles;

  const RomSaveGroup({
    required this.normalizedTitle,
    this.system,
    this.batterySaves = const [],
    this.saveStates = const [],
    this.otherFiles = const [],
  });

  int get totalFiles =>
      batterySaves.length + saveStates.length + otherFiles.length;
}

/// Utilities for ROM and emulator save tracking:
/// - Clean No-Intro / Redump title normalization
/// - Battery save vs. save state classification
/// - Console/system inference from folder names and extensions
/// - Directory scanner that groups saves by game title
class RomTrackerHelper {
  RomTrackerHelper._();

  /// Recommended exclusion patterns when tracking battery/SRAM saves only.
  static const List<String> defaultBatterySaveExcludes = [
    '*.log',
    '*.tmp',
    '*.bak',
    '*.rtc',
    '*.cht',
    '*.oops',
    '*.state',
    '*.state[0-9]*',
    '*.ss[0-9]*',
    '*.st[0-9]*',
    '*.dst',
    '*.p2s',
    '*.savestate',
  ];

  /// Recommended exclusion patterns when tracking save states separately.
  static const List<String> defaultNoisyExcludes = [
    '*.log',
    '*.tmp',
    '*.bak',
    '*.rtc',
    '*.cht',
    '*.oops',
  ];

  static const Set<String> _batteryExtensions = {
    '.sav',
    '.srm',
    '.eep',
    '.sra',
    '.fla',
    '.mpk',
    '.mcr',
    '.mcd',
    '.mc1',
    '.mc2',
    '.ps2',
    '.gci',
    '.dsv',
    '.brm',
    '.nv',
    '.vmu',
    '.sr0',
    '.sram',
  };

  static const Set<String> _configExtensions = {
    '.cfg',
    '.ini',
    '.opt',
    '.rmp',
    '.remap',
    '.toml',
  };

  static const Set<String> _ignoredExtensions = {
    '.log',
    '.tmp',
    '.bak',
    '.rtc',
    '.cht',
    '.oops',
  };

  static final RegExp _saveStateExtPattern = RegExp(
    r'^\.(state\d*|ss\d+|st\d+|dst|p2s|savestate|fs\d+|fr\d+|gs\d*)$',
    caseSensitive: false,
  );

  static final RegExp _tagBlockPattern = RegExp(
    r'\s*(\([^)]*\)|\[[^\]]*\])',
  );

  static final RegExp _trailingNumberPattern = RegExp(
    r'[\s._-]+(?:slot[\s._-]*)?\d{1,3}$',
    caseSensitive: false,
  );

  /// Normalizes a ROM or save filename into a clean game title by stripping
  /// save/state extensions and No-Intro / Redump region, language, revision,
  /// and dump tags (e.g. `(USA)`, `(Rev 1)`, `[!]`, `(En,Fr,De)`).
  static String normalizeRomTitle(String fileNameOrPath) {
    var base = p.basename(fileNameOrPath);
    // Strip stacked extensions like `.state1`, `.sav.bak`, `.srm`.
    while (true) {
      final ext = p.extension(base);
      if (ext.isEmpty) break;
      final lowerExt = ext.toLowerCase();
      if (_batteryExtensions.contains(lowerExt) ||
          _configExtensions.contains(lowerExt) ||
          _ignoredExtensions.contains(lowerExt) ||
          _saveStateExtPattern.hasMatch(lowerExt) ||
          lowerExt == '.rom' ||
          lowerExt == '.iso' ||
          lowerExt == '.chd' ||
          lowerExt == '.zip' ||
          lowerExt == '.7z' ||
          lowerExt == '.nes' ||
          lowerExt == '.sfc' ||
          lowerExt == '.smc' ||
          lowerExt == '.gba' ||
          lowerExt == '.gbc' ||
          lowerExt == '.gb' ||
          lowerExt == '.n64' ||
          lowerExt == '.z64' ||
          lowerExt == '.nds') {
        base = base.substring(0, base.length - ext.length);
      } else {
        break;
      }
    }

    base = base.replaceAll(_tagBlockPattern, '');
    base = base.replaceAll(_trailingNumberPattern, '');
    base = base.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
    return base.isEmpty ? p.basenameWithoutExtension(fileNameOrPath) : base;
  }

  /// Classifies a file inside an emulator/ROM save directory.
  static RomArtifactKind classifyFile(String filePath) {
    final ext = p.extension(filePath).toLowerCase();
    if (_ignoredExtensions.contains(ext)) return RomArtifactKind.ignored;
    if (_saveStateExtPattern.hasMatch(ext)) return RomArtifactKind.saveState;
    if (_batteryExtensions.contains(ext)) return RomArtifactKind.batterySave;
    if (_configExtensions.contains(ext)) return RomArtifactKind.config;
    return RomArtifactKind.other;
  }

  /// Infers a console/system label from folder path segments or file extension.
  static String? inferSystem(String filePath) {
    final lowerPath = filePath.replaceAll('\\', '/').toLowerCase();
    final segments = lowerPath.split('/');

    const folderHints = <String, String>{
      'nes': 'NES',
      'famicom': 'NES',
      'fceux': 'NES',
      'snes': 'SNES',
      'sfc': 'SNES',
      'snes9x': 'SNES',
      'bsnes': 'SNES',
      'gb': 'GB',
      'gameboy': 'GB',
      'gbc': 'GBC',
      'gba': 'GBA',
      'mgba': 'GBA',
      'vba': 'GBA',
      'n64': 'N64',
      'mupen64plus': 'N64',
      'project64': 'N64',
      'nds': 'NDS',
      'desmume': 'NDS',
      'melonds': 'NDS',
      '3ds': '3DS',
      'citra': '3DS',
      'gcn': 'GameCube',
      'gamecube': 'GameCube',
      'gc': 'GameCube',
      'dolphin': 'GameCube/Wii',
      'wii': 'Wii',
      'wiiu': 'Wii U',
      'cemu': 'Wii U',
      'ps1': 'PS1',
      'psx': 'PS1',
      'duckstation': 'PS1',
      'beetle psx': 'PS1',
      'ps2': 'PS2',
      'pcsx2': 'PS2',
      'ps3': 'PS3',
      'rpcs3': 'PS3',
      'psp': 'PSP',
      'ppsspp': 'PSP',
      'genesis': 'Genesis',
      'megadrive': 'Genesis',
      'dreamcast': 'Dreamcast',
      'flycast': 'Dreamcast',
      'switch': 'Switch',
      'ryujinx': 'Switch',
    };

    // Pass 1: exact folder segment match avoids `'snes'` matching `'nes'`
    // or `'gba'`/`'gbc'` matching `'gb'`.
    for (final seg in segments.reversed) {
      final exact = folderHints[seg];
      if (exact != null) return exact;
    }

    // Pass 2: substring match ordered longest-key-first.
    final orderedHints = folderHints.entries.toList()
      ..sort((a, b) => b.key.length.compareTo(a.key.length));
    for (final seg in segments.reversed) {
      for (final entry in orderedHints) {
        if (entry.key.length >= 3 && seg.contains(entry.key)) {
          return entry.value;
        }
      }
    }

    switch (p.extension(lowerPath)) {
      case '.gci':
        return 'GameCube';
      case '.ps2':
      case '.p2s':
        return 'PS2';
      case '.mcr':
      case '.mcd':
      case '.mc1':
      case '.mc2':
        return 'PS1';
      case '.dsv':
        return 'NDS';
      case '.eep':
      case '.mpk':
      case '.sra':
        return 'N64';
      case '.vmu':
        return 'Dreamcast';
      case '.brm':
        return 'Sega CD/Saturn';
      default:
        return null;
    }
  }

  /// Recursively scans [directory] and groups ROM/emulator save files by
  /// normalized game title, separating battery saves from save states.
  static Future<List<RomSaveGroup>> scanDirectory(
    Directory directory, {
    bool includeIgnored = false,
  }) async {
    if (!await directory.exists()) return const [];

    final batteryByTitle = <String, List<RomSaveFile>>{};
    final statesByTitle = <String, List<RomSaveFile>>{};
    final otherByTitle = <String, List<RomSaveFile>>{};
    final systemByTitle = <String, String?>{};

    await for (final entity in directory.list(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is! File) continue;
      final kind = classifyFile(entity.path);
      if (kind == RomArtifactKind.ignored && !includeIgnored) continue;
      if (kind == RomArtifactKind.config) continue;

      final title = normalizeRomTitle(entity.path);
      final system = inferSystem(entity.path);
      systemByTitle[title] ??= system;

      final item = RomSaveFile(
        path: entity.path,
        fileName: p.basename(entity.path),
        kind: kind,
        system: system,
      );

      switch (kind) {
        case RomArtifactKind.batterySave:
          batteryByTitle.putIfAbsent(title, () => []).add(item);
          break;
        case RomArtifactKind.saveState:
          statesByTitle.putIfAbsent(title, () => []).add(item);
          break;
        case RomArtifactKind.other:
        case RomArtifactKind.ignored:
          otherByTitle.putIfAbsent(title, () => []).add(item);
          break;
        case RomArtifactKind.config:
          break;
      }
    }

    final titles = <String>{
      ...batteryByTitle.keys,
      ...statesByTitle.keys,
      ...otherByTitle.keys,
    }.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

    return [
      for (final title in titles)
        RomSaveGroup(
          normalizedTitle: title,
          system: systemByTitle[title],
          batterySaves: batteryByTitle[title] ?? const [],
          saveStates: statesByTitle[title] ?? const [],
          otherFiles: otherByTitle[title] ?? const [],
        ),
    ];
  }
}
