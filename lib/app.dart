import 'package:material_ui/material_ui.dart';

import '../../services/app_state.dart';
import 'ui/theme/app_theme.dart';
import 'ui/screens/home_shell.dart';

class FileStalkerApp extends StatefulWidget {
  final AppState? appState;

  const FileStalkerApp({super.key, this.appState});

  @override
  State<FileStalkerApp> createState() => _FileStalkerAppState();
}

class _FileStalkerAppState extends State<FileStalkerApp> {
  late final AppState _appState;
  late final bool _ownsAppState;

  @override
  void initState() {
    super.initState();
    _ownsAppState = widget.appState == null;
    _appState = widget.appState ?? AppState();
    if (!_appState.isInitialized) {
      _appState.initialize(enableDesktopTray: true);
    }
  }

  @override
  void dispose() {
    if (_ownsAppState) {
      _appState.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'File Stalker',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.darkTheme(),
      home: HomeShell(appState: _appState),
    );
  }
}
