import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../domain/models/branch.dart';
import '../../domain/models/snapshot.dart';
import '../theme/app_theme.dart';

/// Visual Git-like multi-branch commit graph widget.
///
/// Renders snapshots ordered newest-first with branch lanes, parent-child
/// connector curves, branch head pills, and annotation badges.
class CommitGraphWidget extends StatelessWidget {
  final List<Snapshot> snapshots;
  final List<Branch> branches;
  final String currentBranch;
  final String? selectedSnapshotId;
  final ValueChanged<Snapshot> onSelectSnapshot;

  const CommitGraphWidget({
    super.key,
    required this.snapshots,
    required this.branches,
    required this.currentBranch,
    required this.selectedSnapshotId,
    required this.onSelectSnapshot,
  });

  static const double _rowHeight = 72.0;
  static const double _laneWidth = 26.0;
  static const double _leftPadding = 20.0;

  static const List<Color> _laneColors = [
    AppTheme.accentPrimary,
    Color(0xFF34D399),
    Color(0xFFFBBF24),
    Color(0xFFF472B6),
    Color(0xFFA78BFA),
    Color(0xFF38BDF8),
  ];

  @override
  Widget build(BuildContext context) {
    if (snapshots.isEmpty) {
      return const Center(child: Text('No snapshots in repository.'));
    }

    // Order newest first for top-down Git graph reading.
    final ordered = [...snapshots]
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));

    // Assign lane index per branch name ('main' always lane 0).
    final branchNames = <String>['main'];
    for (final b in branches) {
      if (!branchNames.contains(b.name)) branchNames.add(b.name);
    }
    for (final s in ordered) {
      if (!branchNames.contains(s.branch)) branchNames.add(s.branch);
    }
    final laneByBranch = {
      for (var i = 0; i < branchNames.length; i++) branchNames[i]: i,
    };

    final rowById = {
      for (var i = 0; i < ordered.length; i++) ordered[i].id: i,
    };

    final headsBySnapshotId = <String, List<Branch>>{};
    for (final b in branches) {
      headsBySnapshotId.putIfAbsent(b.headSnapshotId, () => []).add(b);
    }

    final graphWidth = _leftPadding + (branchNames.length * _laneWidth) + 12;

    return ListView.builder(
      itemCount: ordered.length,
      itemBuilder: (context, index) {
        final snap = ordered[index];
        final lane = laneByBranch[snap.branch] ?? 0;
        final color = _laneColors[lane % _laneColors.length];
        final isSelected = snap.id == selectedSnapshotId;
        final headBranches = headsBySnapshotId[snap.id] ?? const [];

        return InkWell(
          onTap: () => onSelectSnapshot(snap),
          child: Container(
            height: _rowHeight,
            color: isSelected
                ? AppTheme.accentPrimary.withValues(alpha: 0.14)
                : Colors.transparent,
            child: Row(
              children: [
                SizedBox(
                  width: graphWidth,
                  height: _rowHeight,
                  child: CustomPaint(
                    painter: _GraphRowPainter(
                      snapshot: snap,
                      rowIndex: index,
                      laneIndex: lane,
                      laneColor: color,
                      laneByBranch: laneByBranch,
                      rowById: rowById,
                      allSnapshots: ordered,
                      rowHeight: _rowHeight,
                      laneWidth: _laneWidth,
                      leftPadding: _leftPadding,
                    ),
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 8,
                      horizontal: 8,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Row(
                          children: [
                            if (snap.isOrigin)
                              _Pill(
                                label: 'vault-origin',
                                color: Colors.purple.withValues(alpha: 0.25),
                                borderColor: Colors.purpleAccent,
                              )
                            else
                              _Pill(
                                label: snap.branch,
                                color: color.withValues(alpha: 0.18),
                                borderColor: color,
                              ),
                            for (final b in headBranches) ...[
                              const SizedBox(width: 6),
                              _Pill(
                                label: b.name == currentBranch
                                    ? 'HEAD -> ${b.name}'
                                    : b.name,
                                color: b.name == currentBranch
                                    ? AppTheme.statusClean.withValues(alpha: 0.2)
                                    : Colors.white10,
                                borderColor: b.name == currentBranch
                                    ? AppTheme.statusClean
                                    : Colors.white38,
                              ),
                            ],
                            if (snap.annotation != null && !snap.isOrigin) ...[
                              const SizedBox(width: 6),
                              _Pill(
                                label: snap.annotation!.operationType.displayName,
                                color: Colors.white10,
                                borderColor: Colors.white24,
                              ),
                            ],
                            const Spacer(),
                            Text(
                              snap.id.substring(0, 8),
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 11,
                                color: Colors.grey.shade400,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                snap.isOrigin
                                    ? 'Repository Origin (immutable root)'
                                    : (snap.message ?? 'Snapshot'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontWeight: FontWeight.w500,
                                  fontSize: 13,
                                  color: snap.isOrigin
                                      ? Colors.grey.shade300
                                      : Colors.white,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Text(
                              '${snap.fileTree.length} files • ${DateFormat.MMMd().add_Hms().format(snap.timestamp.toLocal())}',
                              style: TextStyle(
                                fontSize: 11,
                                color: Colors.grey.shade400,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Pill extends StatelessWidget {
  final String label;
  final Color color;
  final Color borderColor;

  const _Pill({
    required this.label,
    required this.color,
    required this.borderColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: borderColor, width: 1),
      ),
      child: Text(
        label,
        style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w600),
      ),
    );
  }
}

class _GraphRowPainter extends CustomPainter {
  final Snapshot snapshot;
  final int rowIndex;
  final int laneIndex;
  final Color laneColor;
  final Map<String, int> laneByBranch;
  final Map<String, int> rowById;
  final List<Snapshot> allSnapshots;
  final double rowHeight;
  final double laneWidth;
  final double leftPadding;

  _GraphRowPainter({
    required this.snapshot,
    required this.rowIndex,
    required this.laneIndex,
    required this.laneColor,
    required this.laneByBranch,
    required this.rowById,
    required this.allSnapshots,
    required this.rowHeight,
    required this.laneWidth,
    required this.leftPadding,
  });

  double _laneX(int lane) => leftPadding + (lane * laneWidth);

  @override
  void paint(Canvas canvas, Size size) {
    final centerY = rowHeight / 2;
    final nodeX = _laneX(laneIndex);

    // Draw pass-through vertical lines for branches active across this row.
    for (final s in allSnapshots) {
      if (s.parentId == null) continue;
      final childRow = rowById[s.id];
      final parentRow = rowById[s.parentId!];
      if (childRow == null || parentRow == null) continue;

      if (childRow < rowIndex && parentRow > rowIndex) {
        final sLane = laneByBranch[s.branch] ?? 0;
        final x = _laneX(sLane);
        final p = Paint()
          ..color = CommitGraphWidget._laneColors[
                  sLane % CommitGraphWidget._laneColors.length]
              .withValues(alpha: 0.55)
          ..strokeWidth = 2.0
          ..style = PaintingStyle.stroke;
        canvas.drawLine(Offset(x, 0), Offset(x, rowHeight), p);
      }
    }

    // Draw incoming edges from children above to this node.
    for (final s in allSnapshots) {
      if (s.parentId == snapshot.id) {
        final childLane = laneByBranch[s.branch] ?? 0;
        final childX = _laneX(childLane);
        final edgePaint = Paint()
          ..color = CommitGraphWidget._laneColors[
              childLane % CommitGraphWidget._laneColors.length]
          ..strokeWidth = 2.0
          ..style = PaintingStyle.stroke;

        if (childLane == laneIndex) {
          canvas.drawLine(Offset(nodeX, 0), Offset(nodeX, centerY), edgePaint);
        } else {
          final path = Path()
            ..moveTo(childX, 0)
            ..cubicTo(childX, centerY * 0.6, nodeX, centerY * 0.4, nodeX, centerY);
          canvas.drawPath(path, edgePaint);
        }
      }
    }

    // Draw outgoing edge from this node down to its parent.
    if (snapshot.parentId != null) {
      final parentSnap = allSnapshots
          .where((e) => e.id == snapshot.parentId)
          .firstOrNull;
      final parentLane =
          parentSnap != null ? (laneByBranch[parentSnap.branch] ?? 0) : laneIndex;
      final parentX = _laneX(parentLane);
      final edgePaint = Paint()
        ..color = laneColor
        ..strokeWidth = 2.0
        ..style = PaintingStyle.stroke;

      if (parentLane == laneIndex) {
        canvas.drawLine(
          Offset(nodeX, centerY),
          Offset(nodeX, rowHeight),
          edgePaint,
        );
      } else {
        final path = Path()
          ..moveTo(nodeX, centerY)
          ..cubicTo(
            nodeX,
            centerY + (rowHeight - centerY) * 0.5,
            parentX,
            centerY + (rowHeight - centerY) * 0.4,
            parentX,
            rowHeight,
          );
        canvas.drawPath(path, edgePaint);
      }
    }

    // Draw the node itself.
    if (snapshot.isOrigin) {
      final diamond = Path()
        ..moveTo(nodeX, centerY - 7)
        ..lineTo(nodeX + 7, centerY)
        ..lineTo(nodeX, centerY + 7)
        ..lineTo(nodeX - 7, centerY)
        ..close();
      canvas.drawPath(diamond, Paint()..color = Colors.purpleAccent);
    } else {
      canvas.drawCircle(
        Offset(nodeX, centerY),
        6.5,
        Paint()..color = laneColor,
      );
      canvas.drawCircle(
        Offset(nodeX, centerY),
        3.0,
        Paint()..color = AppTheme.bgBase,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _GraphRowPainter oldDelegate) {
    return oldDelegate.snapshot.id != snapshot.id ||
        oldDelegate.allSnapshots.length != allSnapshots.length;
  }
}
