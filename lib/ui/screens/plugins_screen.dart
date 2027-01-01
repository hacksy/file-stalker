import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/app_state.dart';
import '../../services/previewer_plugin_registry.dart';
import '../theme/app_theme.dart';

class PluginsScreen extends StatefulWidget {
  final AppState appState;

  const PluginsScreen({super.key, required this.appState});

  @override
  State<PluginsScreen> createState() => _PluginsScreenState();
}

class _PluginsScreenState extends State<PluginsScreen> {
  List<PreviewerPluginInfo> _plugins = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    setState(() => _loading = true);
    final list = await widget.appState.previewerPluginRegistry.listPlugins();
    if (mounted) {
      setState(() {
        _plugins = list;
        _loading = false;
      });
    }
  }

  Future<void> _importLuaScript() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['lua'],
    );
    if (files.isEmpty || files.first.path == null) return;
    final imported =
        await widget.appState.importLuaViewerScript(files.first.path!);
    await _reload();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Imported previewer "${imported.fileName}".')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final registry = widget.appState.previewerPluginRegistry;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
          child: Row(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Previewer Plugins',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                  ),
                  SelectableText(
                    'Directory: ${registry.viewersDirectoryPath}',
                    style: const TextStyle(
                      fontSize: 11,
                      fontFamily: 'monospace',
                      color: AppTheme.textMuted,
                    ),
                  ),
                ],
              ),
              const Spacer(),
              OutlinedButton.icon(
                icon: const Icon(Icons.refresh, size: 16),
                label: const Text('Rescan'),
                onPressed: _reload,
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                icon: const Icon(Icons.upload_file, size: 16),
                label: const Text('Add .lua Plugin'),
                onPressed: _importLuaScript,
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: _plugins.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final plugin = _plugins[index];
                    final isLua = plugin.kind == PreviewerPluginKind.lua;
                    return Card(
                      child: ListTile(
                        leading: Icon(
                          isLua
                              ? Icons.description_outlined
                              : Icons.extension_outlined,
                          color: plugin.enabled
                              ? (isLua
                                  ? AppTheme.accentSecondary
                                  : AppTheme.accentPrimary)
                              : AppTheme.textMuted,
                        ),
                        title: Row(
                          children: [
                            Text(
                              plugin.displayName,
                              style: const TextStyle(fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: (isLua
                                        ? AppTheme.accentSecondary
                                        : AppTheme.accentPrimary)
                                    .withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(
                                isLua ? 'LUA' : 'DART',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: isLua
                                      ? AppTheme.accentSecondary
                                      : AppTheme.accentPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        subtitle: Text(
                          'Keys: ${plugin.viewerKeys.isEmpty ? "Universal fallback" : plugin.viewerKeys.join(", ")}'
                          '${plugin.description != null ? "\n${plugin.description}" : ""}',
                          style: const TextStyle(
                            fontSize: 11,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                        trailing: Switch(
                          value: plugin.enabled,
                          onChanged: (v) {
                            registry.setEnabled(plugin.id, v);
                            setState(() {});
                            _reload();
                          },
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
