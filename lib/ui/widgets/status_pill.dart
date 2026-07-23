import 'package:flutter/material.dart';

import '../theme/app_dimens.dart';
import '../theme/app_typography.dart';

/// A compact status badge — `Low`, `Near expiry`, `Overdue` — drawn as a filled
/// pill in a semantic colour so a state reads at a glance across a dense list.
///
/// Colours are passed in (from [KhataColors]) rather than chosen here, so the
/// meaning stays owned by the theme.
class StatusPill extends StatelessWidget {
  const StatusPill({
    super.key,
    required this.label,
    required this.foreground,
    required this.background,
    this.icon,
  });

  final String label;
  final Color foreground;
  final Color background;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppDimens.s, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: AppDimens.pillRadius,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: foreground),
            const SizedBox(width: 3),
          ],
          Text(
            label,
            style: AppTypography.numeric(Theme.of(context).textTheme.labelSmall)
                .copyWith(color: foreground, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}
