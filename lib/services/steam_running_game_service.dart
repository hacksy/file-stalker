import 'dart:async';
import 'dart:io';

/// Detects the currently running Steam game on Windows by reading
/// `HKCU\Software\Valve\Steam\RunningAppID` (off by default).
///
/// When enabled, `AppState` switches the active game automatically to match
/// the Steam game being played—which also scopes `WindowsRegistryWatcher` to
/// that active game.
class SteamRunningGameService {
  bool enabled;
  Duration pollInterval;
  void Function(String? appId)? onRunningAppIdChanged;

  Timer? _timer;
  String? _lastAppId;

  SteamRunningGameService({
    this.enabled = false,
    this.pollInterval = const Duration(seconds: 5),
    this.onRunningAppIdChanged,
  });

  static bool get isSupported => Platform.isWindows;

  /// Parses `reg query HKCU\Software\Valve\Steam /v RunningAppID` output.
  /// Returns the decimal AppID string when non-zero, or `null` when idle.
  static String? parseRunningAppId(String stdout) {
    final match = RegExp(
      r'RunningAppID\s+REG_DWORD\s+(0x[0-9a-fA-F]+|\d+)',
      caseSensitive: false,
    ).firstMatch(stdout);
    if (match == null) return null;

    final raw = match.group(1)!;
    final parsed = raw.toLowerCase().startsWith('0x')
        ? int.tryParse(raw.substring(2), radix: 16)
        : int.tryParse(raw);
    if (parsed == null || parsed <= 0) return null;
    return parsed.toString();
  }

  void setEnabled(bool value) {
    enabled = value;
    if (enabled && isSupported) {
      _start();
    } else {
      stop();
    }
  }

  void _start() {
    if (_timer != null) return;
    _poll();
    _timer = Timer.periodic(pollInterval, (_) => _poll());
  }

  Future<void> _poll() async {
    if (!enabled || !isSupported) return;
    try {
      final res = await Process.run(
        'reg',
        ['query', r'HKCU\Software\Valve\Steam', '/v', 'RunningAppID'],
      );
      if (res.exitCode != 0) return;
      final appId = parseRunningAppId(res.stdout.toString());
      if (appId != _lastAppId) {
        _lastAppId = appId;
        onRunningAppIdChanged?.call(appId);
      }
    } catch (_) {
      // Ignore registry read errors cleanly.
    }
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  void dispose() {
    stop();
  }
}
