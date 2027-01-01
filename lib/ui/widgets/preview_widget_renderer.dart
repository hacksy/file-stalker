import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// Renders a declarative Flutter-style widget map (returned by a Lua or JSON
/// snapshot previewer script) as real native Flutter widgets inside the
/// 400x400 preview slot—no HTML/CSS or WebView required.
///
/// Supported node `type` values:
/// - `Card`, `Container` / `Box`
/// - `Column`, `Row`, `Stack`
/// - `Text`, `Image` (`src` or `previewFile`)
/// - `LinearProgressIndicator` / `Bar`
/// - `Chip` / `Badge`, `Link`
/// - `Divider`, `SizedBox`
class PreviewWidgetRenderer extends StatelessWidget {
  final Map<String, dynamic> tree;
  final List<Map<String, dynamic>> snapshotFiles;

  const PreviewWidgetRenderer({
    super.key,
    required this.tree,
    this.snapshotFiles = const [],
  });

  @override
  Widget build(BuildContext context) {
    return _buildNode(tree);
  }

  Widget _buildNode(dynamic raw) {
    if (raw is! Map) return const SizedBox.shrink();
    final node = raw.map((k, v) => MapEntry(k.toString(), v));
    final type = (node['type']?.toString() ?? '').toLowerCase();

    switch (type) {
      case 'card':
        return Card(
          color: _parseColor(node['color']) ?? AppTheme.bgElevated,
          elevation: _toDouble(node['elevation']) ?? 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(_toDouble(node['radius']) ?? 10),
            side: BorderSide(
              color: _parseColor(node['borderColor']) ?? AppTheme.borderSubtle,
            ),
          ),
          child: Padding(
            padding: EdgeInsets.all(_toDouble(node['padding']) ?? 12),
            child: node['child'] != null
                ? _buildNode(node['child'])
                : _buildChildrenColumn(node['children'], node['spacing']),
          ),
        );

      case 'container':
      case 'box':
        return Container(
          width: _toDouble(node['width']),
          height: _toDouble(node['height']),
          padding: EdgeInsets.all(_toDouble(node['padding']) ?? 8),
          decoration: BoxDecoration(
            color: _parseColor(node['color'] ?? node['bg']),
            borderRadius: BorderRadius.circular(_toDouble(node['radius']) ?? 0),
            border: node['borderColor'] != null
                ? Border.all(color: _parseColor(node['borderColor'])!)
                : null,
          ),
          child: node['child'] != null
              ? _buildNode(node['child'])
              : (node['children'] != null
                  ? _buildChildrenColumn(node['children'], node['spacing'])
                  : null),
        );

      case 'column':
        return _buildChildrenColumn(
          node['children'],
          node['spacing'] ?? node['gap'],
        );

      case 'row':
        final spacing = _toDouble(node['spacing'] ?? node['gap']) ?? 0;
        final children = _listNodes(node['children']);
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: _intersperse(
            children,
            SizedBox(width: spacing),
          ),
        );

      case 'stack':
        return Stack(
          alignment: Alignment.center,
          children: _listNodes(node['children']),
        );

      case 'text':
        return Text(
          (node['value'] ?? node['text'] ?? '').toString(),
          style: TextStyle(
            fontSize: _toDouble(node['size']) ?? 12,
            color: _parseColor(node['color']) ?? AppTheme.textPrimary,
            fontWeight:
                node['bold'] == true ? FontWeight.w700 : FontWeight.w400,
          ),
        );

      case 'image':
        final path = _resolveImagePath(node);
        if (path == null || !File(path).existsSync()) {
          return Container(
            width: _toDouble(node['width']),
            height: _toDouble(node['height']) ?? 100,
            color: AppTheme.bgBase,
            alignment: Alignment.center,
            child: const Icon(
              Icons.image_not_supported_outlined,
              color: AppTheme.textMuted,
            ),
          );
        }
        return ClipRRect(
          borderRadius: BorderRadius.circular(_toDouble(node['radius']) ?? 6),
          child: Image.file(
            File(path),
            width: _toDouble(node['width']),
            height: _toDouble(node['height']),
            fit: _parseFit(node['fit']),
          ),
        );

      case 'linearprogressindicator':
      case 'bar':
      case 'progress':
        final value = _toDouble(node['value']) ?? 0;
        final max = _toDouble(node['max']) ?? 1;
        final ratio = max <= 0 ? 0.0 : (value / max).clamp(0.0, 1.0);
        final color = _parseColor(node['color']) ?? AppTheme.accentPrimary;
        final label = node['label']?.toString();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (label != null) ...[
              Row(
                children: [
                  Text(
                    label,
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    max == 1
                        ? '${(ratio * 100).round()}%'
                        : '${value.toStringAsFixed(0)} / ${max.toStringAsFixed(0)}',
                    style: const TextStyle(
                      fontSize: 10,
                      fontFamily: 'monospace',
                      color: AppTheme.textMuted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
            ],
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: ratio,
                minHeight: 7,
                color: color,
                backgroundColor: AppTheme.bgBase,
              ),
            ),
          ],
        );

      case 'chip':
      case 'badge':
        final color = _parseColor(node['color']) ?? AppTheme.accentPrimary;
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: color.withValues(alpha: 0.7)),
          ),
          child: Text(
            (node['label'] ?? node['text'] ?? '').toString(),
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        );

      case 'link':
        final label = (node['label'] ?? node['url'] ?? '').toString();
        final url = (node['url'] ?? '').toString();
        return Tooltip(
          message: url,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.link, size: 13, color: AppTheme.accentSecondary),
              const SizedBox(width: 4),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 11,
                  color: AppTheme.accentSecondary,
                  decoration: TextDecoration.underline,
                ),
              ),
            ],
          ),
        );

      case 'divider':
        return Divider(
          height: _toDouble(node['height']) ?? 12,
          color: _parseColor(node['color']) ?? AppTheme.borderSubtle,
        );

      case 'sizedbox':
      case 'spacer':
        return SizedBox(
          width: _toDouble(node['width']),
          height: _toDouble(node['height']) ?? 8,
        );

      default:
        return const SizedBox.shrink();
    }
  }

  Widget _buildChildrenColumn(dynamic rawChildren, dynamic rawSpacing) {
    final spacing = _toDouble(rawSpacing) ?? 0;
    final children = _listNodes(rawChildren);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: _intersperse(children, SizedBox(height: spacing)),
    );
  }

  List<Widget> _listNodes(dynamic rawChildren) {
    if (rawChildren is! List) return const [];
    return rawChildren.map(_buildNode).toList();
  }

  List<Widget> _intersperse(List<Widget> items, Widget separator) {
    if (items.length <= 1) return items;
    final out = <Widget>[];
    for (var i = 0; i < items.length; i++) {
      out.add(items[i]);
      if (i < items.length - 1) out.add(separator);
    }
    return out;
  }

  String? _resolveImagePath(Map<String, dynamic> node) {
    final src = (node['src'] ?? node['path'])?.toString();
    if (src != null && src.isNotEmpty) return src;
    final previewFile = node['previewFile']?.toString();
    if (previewFile != null && previewFile.isNotEmpty) {
      for (final f in snapshotFiles) {
        if ((f['fileName'] as String?)?.toLowerCase() ==
            previewFile.toLowerCase()) {
          return f['objectPath'] as String?;
        }
      }
    }
    return null;
  }

  static double? _toDouble(dynamic value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value);
    return null;
  }

  static Color? _parseColor(dynamic value) {
    if (value is! String) return null;
    final hex = value.trim().replaceAll('#', '');
    if (hex.length == 6) {
      final parsed = int.tryParse('FF$hex', radix: 16);
      if (parsed != null) return Color(parsed);
    } else if (hex.length == 8) {
      final parsed = int.tryParse(hex, radix: 16);
      if (parsed != null) return Color(parsed);
    }
    return null;
  }

  static BoxFit _parseFit(dynamic value) {
    switch ((value?.toString() ?? '').toLowerCase()) {
      case 'cover':
        return BoxFit.cover;
      case 'fill':
        return BoxFit.fill;
      default:
        return BoxFit.contain;
    }
  }
}
