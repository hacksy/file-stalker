import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../domain/models/game.dart';
import '../theme/app_theme.dart';

class GameCard extends StatelessWidget {
  final Game game;
  final bool isSelected;
  final VoidCallback onTap;
  final VoidCallback onOpenDetails;

  const GameCard({
    super.key,
    required this.game,
    required this.isSelected,
    required this.onTap,
    required this.onOpenDetails,
  });

  @override
  Widget build(BuildContext context) {
    final statusColor = switch (game.repositoryStatus) {
      RepositoryStatus.initialized => AppTheme.statusClean,
      RepositoryStatus.pendingChanges => AppTheme.statusPending,
      RepositoryStatus.error => AppTheme.statusError,
      RepositoryStatus.none => Colors.grey,
    };

    return InkWell(
      onTap: onTap,
      onDoubleTap: onOpenDetails,
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        decoration: BoxDecoration(
          color: AppTheme.bgSurface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSelected ? AppTheme.accentPrimary : AppTheme.borderSubtle,
            width: isSelected ? 2 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _buildCoverImage(),
                  Positioned(
                    top: 8,
                    left: 8,
                    child: _Badge(
                      label: game.provider.displayName,
                      color: Colors.black.withValues(alpha: 0.72),
                      textColor: Colors.white,
                    ),
                  ),
                  Positioned(
                    top: 8,
                    right: 8,
                    child: _Badge(
                      label: game.repositoryStatus.displayName,
                      color: statusColor.withValues(alpha: 0.2),
                      borderColor: statusColor,
                      textColor: statusColor,
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    game.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                  ),
                  if (game.tags.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Wrap(
                      spacing: 4,
                      runSpacing: 2,
                      children: game.tags
                          .take(2)
                          .map((t) => Text(
                                '#$t',
                                style: const TextStyle(
                                  fontSize: 10,
                                  color: AppTheme.accentSecondary,
                                  fontWeight: FontWeight.w500,
                                ),
                              ))
                          .toList(),
                    ),
                  ],
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          game.lastSnapshotAt != null
                              ? 'Last: ${DateFormat.MMMd().add_Hm().format(game.lastSnapshotAt!.toLocal())}'
                              : 'No snapshots yet',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            color: Colors.grey.shade400,
                          ),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.open_in_new, size: 16),
                        tooltip: 'Game Details',
                        visualDensity: VisualDensity.compact,
                        onPressed: onOpenDetails,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCoverImage() {
    if (game.coverImagePath != null && File(game.coverImagePath!).existsSync()) {
      return Image.file(
        File(game.coverImagePath!),
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => _fallbackArt(),
      );
    }
    return _fallbackArt();
  }

  Widget _fallbackArt() {
    return Container(
      color: AppTheme.bgElevated,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.sports_esports_outlined,
              size: 40,
              color: Colors.grey.shade600,
            ),
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(
                game.name,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: Colors.grey.shade500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  final String label;
  final Color color;
  final Color? borderColor;
  final Color textColor;

  const _Badge({
    required this.label,
    required this.color,
    this.borderColor,
    required this.textColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(5),
        border: borderColor != null ? Border.all(color: borderColor!) : null,
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: textColor,
        ),
      ),
    );
  }
}
