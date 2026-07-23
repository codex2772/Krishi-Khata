import 'package:flutter/material.dart';

import '../theme/app_dimens.dart';

/// A small on-screen keyboard hint — e.g. `Enter · add line`, `F2 · save`.
///
/// This tool's advantage is speed on a keyboard; the hints make that advantage
/// *visible* so a new counter-hand learns the fast path without a manual. The
/// key cap is drawn as a subtle outlined chip, the action label muted.
class KeyHint extends StatelessWidget {
  const KeyHint({super.key, required this.keyLabel, required this.action});

  /// The key(s) to press, e.g. `Enter`, `F2`, `Esc`.
  final String keyLabel;

  /// What the key does, e.g. `add line`, `save`.
  final String action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
            borderRadius: const BorderRadius.all(Radius.circular(4)),
            border: Border.all(color: scheme.outlineVariant),
          ),
          child: Text(
            keyLabel,
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.onSurface,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(width: 5),
        Text(action, style: theme.textTheme.labelSmall),
      ],
    );
  }
}

/// A horizontal, wrapping strip of [KeyHint]s for a screen's action footer.
class KeyHintBar extends StatelessWidget {
  const KeyHintBar({super.key, required this.hints});

  final List<KeyHint> hints;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: AppDimens.m,
      runSpacing: AppDimens.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: hints,
    );
  }
}
