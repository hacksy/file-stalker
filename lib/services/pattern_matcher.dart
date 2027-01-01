import 'dart:io';

import 'package:path/path.dart' as p;

import '../domain/models/game_pattern.dart';

/// Utilities for matching file exclusion rules (globs, extensions, relative
/// paths, folder names) and resolving OS-specific path templates.
class PatternMatcher {
  PatternMatcher._();

  /// Normalizes a path to forward slashes for cross-platform pattern matching.
  static String normalizeSlashes(String path) => path.replaceAll(r'\', '/');

  /// Returns `true` if [relativePath] (or [fileName]) matches any pattern in
  /// [patterns].
  ///
  /// Supported pattern forms:
  /// - Folder name or trailing slash: `cache/`, `logs/`, `node_modules`
  /// - File extension glob: `*.tmp`, `*.bak`, `*.log`
  /// - Exact file name: `session.lock`, `Thumbs.db`
  /// - Relative path / glob: `sub/*.dat`, `saves/**/temp/*`, `backup/*.sav`
  static bool isExcluded({
    required String relativePath,
    required List<String> patterns,
    bool caseSensitive = false,
  }) {
    if (patterns.isEmpty) return false;
    final normRel = normalizeSlashes(relativePath).replaceAll(RegExp(r'^/+'), '');
    final segments = normRel.split('/').where((s) => s.isNotEmpty).toList();
    final fileName = segments.isNotEmpty ? segments.last : normRel;

    for (final rawPattern in patterns) {
      final trimmed = rawPattern.trim();
      if (trimmed.isEmpty) continue;

      final pattern = normalizeSlashes(trimmed);
      final isDirOnly = pattern.endsWith('/');
      final cleanPattern = isDirOnly
          ? pattern.substring(0, pattern.length - 1).replaceAll(RegExp(r'^/+'), '')
          : pattern.replaceAll(RegExp(r'^/+'), '');

      if (cleanPattern.isEmpty) continue;

      // Directory pattern (e.g. `cache/` or `temp/sub/`): match any parent
      // directory segment or path prefix.
      if (isDirOnly) {
        final dirSegments = segments.length > 1
            ? segments.sublist(0, segments.length - 1)
            : const <String>[];
        if (!cleanPattern.contains('/')) {
          final regex = _globToRegExp(cleanPattern, caseSensitive: caseSensitive);
          if (dirSegments.any((seg) => regex.hasMatch(seg))) {
            return true;
          }
        } else {
          final regex = _globToRegExp(
            '$cleanPattern/**',
            caseSensitive: caseSensitive,
          );
          if (regex.hasMatch(normRel)) return true;
        }
        continue;
      }

      // Simple name/extension pattern without slash (e.g. `*.tmp`, `cache`, `session.lock`).
      if (!cleanPattern.contains('/')) {
        final regex = _globToRegExp(cleanPattern, caseSensitive: caseSensitive);
        // Match against file name or any directory segment name.
        if (regex.hasMatch(fileName)) return true;
        if (!cleanPattern.contains('*') && !cleanPattern.contains('?')) {
          if (segments.any((seg) => regex.hasMatch(seg))) return true;
        }
        continue;
      }

      // Relative path or glob pattern containing slashes.
      final regex = _globToRegExp(cleanPattern, caseSensitive: caseSensitive);
      if (regex.hasMatch(normRel)) return true;
    }

    return false;
  }

  /// Resolves OS environment variables and path template tokens such as
  /// `%APPDATA%`, `%LOCALAPPDATA%`, `%USERPROFILE%`, `$HOME`, and `~`.
  static String resolvePathTemplate(
    String template, {
    Map<String, String>? environment,
  }) {
    final env = environment ?? Platform.environment;
    var result = template;

    // Expand leading ~ to HOME/USERPROFILE.
    if (result == '~' || result.startsWith('~/') || result.startsWith(r'~\')) {
      final home = env['HOME'] ?? env['USERPROFILE'] ?? '';
      if (home.isNotEmpty) {
        result = home + result.substring(1);
      }
    }

    // Expand Windows-style %VAR% tokens (case-insensitive lookup).
    result = result.replaceAllMapped(RegExp(r'%([A-Za-z0-9_]+)%'), (m) {
      final key = m.group(1)!;
      final found = _lookupEnv(env, key);
      return found ?? m.group(0)!;
    });

    // Expand POSIX-style $VAR and ${VAR} tokens.
    result = result.replaceAllMapped(RegExp(r'\$\{([A-Za-z0-9_]+)\}'), (m) {
      final key = m.group(1)!;
      return _lookupEnv(env, key) ?? m.group(0)!;
    });
    result = result.replaceAllMapped(RegExp(r'\$([A-Za-z_][A-Za-z0-9_]*)'), (m) {
      final key = m.group(1)!;
      return _lookupEnv(env, key) ?? m.group(0)!;
    });

    return p.normalize(result);
  }

  /// Tests [pattern] against the current OS and local filesystem, returning
  /// the resolved path if it exists.
  static Future<({GamePatternDefinition pattern, String resolvedPath, bool exists})>
      evaluatePattern(
    GamePatternDefinition pattern, {
    Map<String, String>? environment,
  }) async {
    final resolved = resolvePathTemplate(
      pattern.pathTemplate,
      environment: environment,
    );
    final exists = pattern.isDirectory
        ? await Directory(resolved).exists()
        : await File(resolved).exists();
    return (pattern: pattern, resolvedPath: resolved, exists: exists);
  }

  /// Returns the current operating system tag (`windows`, `macos`, `linux`, `android`).
  static String get currentPlatformTag {
    if (Platform.isWindows) return 'windows';
    if (Platform.isMacOS) return 'macos';
    if (Platform.isLinux) return 'linux';
    if (Platform.isAndroid) return 'android';
    return Platform.operatingSystem.toLowerCase();
  }

  static String? _lookupEnv(Map<String, String> env, String key) {
    if (env.containsKey(key)) return env[key];
    final lower = key.toLowerCase();
    for (final entry in env.entries) {
      if (entry.key.toLowerCase() == lower) {
        return entry.value;
      }
    }
    return null;
  }

  static RegExp _globToRegExp(String glob, {required bool caseSensitive}) {
    final sb = StringBuffer('^');
    var i = 0;
    while (i < glob.length) {
      final c = glob[i];
      if (c == '*') {
        if (i + 1 < glob.length && glob[i + 1] == '*') {
          // `**/` matches zero or more directories.
          if (i + 2 < glob.length && glob[i + 2] == '/') {
            sb.write('(?:.*/)?');
            i += 3;
          } else {
            sb.write('.*');
            i += 2;
          }
        } else {
          sb.write('[^/]*');
          i++;
        }
      } else if (c == '?') {
        sb.write('[^/]');
        i++;
      } else if (r'\.+^$()|[]{}'.contains(c)) {
        sb.write('\\$c');
        i++;
      } else {
        sb.write(c);
        i++;
      }
    }
    sb.write(r'$');
    return RegExp(sb.toString(), caseSensitive: caseSensitive);
  }
}
