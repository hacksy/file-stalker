import 'dart:io';

import 'package:tray_manager/legacy.dart';
import 'package:window_manager/legacy.dart';

import 'app_state.dart';

/// Manages desktop (Windows, macOS, Linux) background execution, window
/// minimization, and system tray integration so [FileTrackerService] continues
/// monitoring game files when the window is minimized or closed to the tray.
class BackgroundTrayService with WindowListener, TrayListener {
  final AppState _appState;
  bool _initialized = false;

  bool runInBackgroundOnClose = true;
  bool minimizeToTray = false;

  BackgroundTrayService(this._appState);

  static bool get isSupportedPlatform =>
      Platform.isWindows || Platform.isMacOS || Platform.isLinux;

  Future<void> initialize() async {
    if (_initialized || !isSupportedPlatform) return;

    await windowManager.ensureInitialized();
    windowManager.addListener(this);
    await windowManager.setPreventClose(runInBackgroundOnClose);

    trayManager.addListener(this);
    if (Platform.isWindows) {
      await trayManager.setIcon('assets/app_icon.ico');
    }
    await trayManager.setToolTip('File Stalker — Game Save Versioning');
    await _rebuildTrayMenu();

    _initialized = true;
  }

  Future<void> updateBehavior({
    bool? newRunInBackgroundOnClose,
    bool? newMinimizeToTray,
  }) async {
    if (newRunInBackgroundOnClose != null) {
      runInBackgroundOnClose = newRunInBackgroundOnClose;
      if (_initialized) {
        await windowManager.setPreventClose(runInBackgroundOnClose);
      }
    }
    if (newMinimizeToTray != null) {
      minimizeToTray = newMinimizeToTray;
    }
  }

  Future<void> _rebuildTrayMenu() async {
    final autoLabel = _appState.autoSnapshotEnabled
        ? 'Auto-Snapshot: On (Click to Pause)'
        : 'Auto-Snapshot: Off (Click to Resume)';
    final menu = Menu(
      items: [
        MenuItem(key: 'show', label: 'Open File Stalker'),
        MenuItem(key: 'toggle_auto', label: autoLabel),
        MenuItem.separator(),
        MenuItem(key: 'quit', label: 'Quit'),
      ],
    );
    await trayManager.setContextMenu(menu);
  }

  Future<void> showWindow() async {
    if (!_initialized) return;
    if (await windowManager.isMinimized()) {
      await windowManager.restore();
    }
    await windowManager.show();
    await windowManager.focus();
  }

  Future<void> quitApp() async {
    if (_initialized) {
      windowManager.removeListener(this);
      trayManager.removeListener(this);
      await trayManager.destroy();
      await windowManager.setPreventClose(false);
    }
    _appState.dispose();
    if (_initialized) {
      await windowManager.close();
    }
  }

  @override
  void onWindowClose() async {
    if (runInBackgroundOnClose) {
      await windowManager.hide();
    } else {
      await quitApp();
    }
  }

  @override
  void onWindowMinimize() async {
    if (minimizeToTray) {
      await windowManager.hide();
    }
    // Otherwise, the window stays minimized in the Windows taskbar while
    // FileTrackerService continues running in the background.
  }

  @override
  void onTrayIconMouseDown() async {
    await showWindow();
  }

  @override
  void onTrayIconRightMouseDown() async {
    await _rebuildTrayMenu();
    await trayManager.popUpContextMenu();
  }

  @override
  void onTrayMenuItemClick(MenuItem menuItem) async {
    switch (menuItem.key) {
      case 'show':
        await showWindow();
      case 'toggle_auto':
        _appState.updateSettings(
          newAutoSnapshotEnabled: !_appState.autoSnapshotEnabled,
        );
        await _rebuildTrayMenu();
      case 'quit':
        await quitApp();
    }
  }

  Future<void> dispose() async {
    if (!_initialized) return;
    windowManager.removeListener(this);
    trayManager.removeListener(this);
    await trayManager.destroy();
    _initialized = false;
  }
}
