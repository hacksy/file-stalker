import 'package:flutter_test/flutter_test.dart';

import 'package:file_stalker/services/steam_running_game_service.dart';

void main() {
  test('parseRunningAppId parses hex DWORD, ignores zero and missing values', () {
    const runningHex = r'''
HKEY_CURRENT_USER\Software\Valve\Steam
    RunningAppID    REG_DWORD    0x130194
''';
    expect(SteamRunningGameService.parseRunningAppId(runningHex), '1245588');

    const idle = r'''
HKEY_CURRENT_USER\Software\Valve\Steam
    RunningAppID    REG_DWORD    0x0
''';
    expect(SteamRunningGameService.parseRunningAppId(idle), isNull);

    expect(SteamRunningGameService.parseRunningAppId(''), isNull);
  });

  test('SteamRunningGameService is off by default', () {
    final svc = SteamRunningGameService();
    expect(svc.enabled, isFalse);
    svc.dispose();
  });
}
