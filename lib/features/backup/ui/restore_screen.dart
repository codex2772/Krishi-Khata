import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/auth/session_controller.dart';
import '../../../l10n/app_localizations.dart';
import '../../../ui/theme/app_dimens.dart';
import '../data/restore_service.dart';
import '../domain/restore.dart';

/// Pick a backup and put it back.
///
/// The language here is deliberately plain — no "snapshot", no "database", no
/// "commit". A shopkeeper choosing between two backups needs a date, a size,
/// and a clear statement of what will change.
class RestoreScreen extends StatefulWidget {
  const RestoreScreen({super.key, this.session});

  final SessionController? session;

  @override
  State<RestoreScreen> createState() => _RestoreScreenState();
}

class _RestoreScreenState extends State<RestoreScreen> {
  List<SnapshotInfo>? _snapshots;
  bool _busy = false;
  bool _loaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_loaded) {
      _loaded = true;
      _load();
    }
  }

  Future<void> _load() async {
    final list = await AppScope.of(context).restore.listSnapshots();
    if (mounted) setState(() => _snapshots = list);
  }

  bool get _syncConnected => widget.session?.isConnected ?? false;

  String? get _dbPath => AppScope.of(context).restore.databasePath;

  Future<void> _choose(SnapshotInfo snapshot) async {
    final l10n = AppLocalizations.of(context);
    final scope = AppScope.of(context);
    final messenger = ScaffoldMessenger.of(context);

    setState(() => _busy = true);
    // Read the backup before asking, so the confirmation can describe it.
    final info = await scope.restore.inspect(snapshot.path);
    if (!mounted) return;
    setState(() => _busy = false);

    if (!info.ok) {
      messenger.showSnackBar(SnackBar(
        content: Text(info.verdict == SnapshotVerdict.outdatedSchema
            ? l10n.restoreOutdated
            : l10n.restoreRejected(info.detail ?? '')),
      ));
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.restoreConfirmTitle),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(l10n.restoreConfirmBody(_friendly(snapshot.takenAt))),
              const SizedBox(height: AppDimens.m),
              Text(
                l10n.restoreConfirmContents(
                  info.customerCount,
                  info.ledgerEntryCount,
                  info.productCount,
                ),
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
              const SizedBox(height: AppDimens.m),
              Text(
                l10n.restoreConfirmSafety,
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: const Key('restore-confirm'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.restoreConfirmAction),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    final result = await scope.restore
        .prepareRestore(snapshot.path, syncConnected: _syncConnected);
    if (!mounted) return;
    setState(() => _busy = false);

    switch (result.outcome) {
      case RestoreOutcome.staged:
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(l10n.restoreStagedTitle),
            content:
                Text(l10n.restoreStagedBody(result.safetyBackupPath ?? '')),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: Text(l10n.close),
              ),
            ],
          ),
        );
        if (mounted) setState(() {});
      case RestoreOutcome.blockedBySync:
        messenger
            .showSnackBar(SnackBar(content: Text(l10n.restoreBlockedBySync)));
      case RestoreOutcome.rejected:
        messenger.showSnackBar(SnackBar(
          content: Text(result.outdated
              ? l10n.restoreOutdated
              : l10n.restoreRejected(result.detail ?? '')),
        ));
      case RestoreOutcome.unsupportedPlatform:
        messenger
            .showSnackBar(SnackBar(content: Text(l10n.restoreUnsupported)));
      case RestoreOutcome.noSnapshots:
      case RestoreOutcome.failed:
        messenger.showSnackBar(
            SnackBar(content: Text(l10n.restoreFailed(result.detail ?? ''))));
    }
  }

  void _cancelPending() {
    final l10n = AppLocalizations.of(context);
    final path = _dbPath;
    if (path == null) return;
    RestoreService.cancelPendingRestore(path);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(l10n.restoreCancelled)));
    setState(() {});
  }

  static String _friendly(DateTime at) {
    final t = at.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} '
        '${two(t.hour)}:${two(t.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final snapshots = _snapshots;
    final dbPath = _dbPath;
    final pending = dbPath != null && RestoreService.hasPendingRestore(dbPath);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.restoreTitle)),
      body: ListView(
        padding: AppDimens.screenPad,
        children: [
          if (pending) ...[
            _Banner(
              title: l10n.restorePendingTitle,
              body: l10n.restorePendingBody,
              action: TextButton(
                key: const Key('restore-cancel-pending'),
                onPressed: _cancelPending,
                child: Text(l10n.restoreCancelPending),
              ),
            ),
            const SizedBox(height: AppDimens.m),
          ],
          if (_syncConnected) ...[
            _Banner(title: '', body: l10n.restoreBlockedBySync),
            const SizedBox(height: AppDimens.m),
          ],
          Text(l10n.settingsRestoreNote, style: theme.textTheme.bodySmall),
          const SizedBox(height: AppDimens.l),
          if (_busy) const LinearProgressIndicator(),
          if (snapshots == null)
            const Padding(
              padding: EdgeInsets.all(AppDimens.xl),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (snapshots.isEmpty)
            Text(l10n.restoreNoSnapshots, style: theme.textTheme.bodyMedium)
          else
            for (final s in snapshots)
              _SnapshotTile(
                snapshot: s,
                subtitle:
                    l10n.restoreTakenOn(_friendly(s.takenAt), s.sizeLabel),
                actionLabel: l10n.restoreThisOne,
                enabled: !_busy && !_syncConnected,
                onPressed: () => _choose(s),
              ),
        ],
      ),
    );
  }
}

class _SnapshotTile extends StatelessWidget {
  const _SnapshotTile({
    required this.snapshot,
    required this.subtitle,
    required this.actionLabel,
    required this.enabled,
    required this.onPressed,
  });

  final SnapshotInfo snapshot;
  final String subtitle;
  final String actionLabel;
  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      constraints: const BoxConstraints(minHeight: AppDimens.rowMinHeight),
      decoration: BoxDecoration(
        border:
            Border(bottom: BorderSide(color: theme.colorScheme.outlineVariant)),
      ),
      padding: const EdgeInsets.symmetric(vertical: AppDimens.s),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(subtitle, style: theme.textTheme.bodyMedium),
                Text(snapshot.fileName,
                    style: theme.textTheme.bodySmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
          const SizedBox(width: AppDimens.m),
          OutlinedButton(
            key: Key('restore-use-${snapshot.fileName}'),
            onPressed: enabled ? onPressed : null,
            child: Text(actionLabel),
          ),
        ],
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.title, required this.body, this.action});

  final String title;
  final String body;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(AppDimens.m),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: AppDimens.cardRadius,
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title.isNotEmpty) Text(title, style: theme.textTheme.titleSmall),
          Text(body, style: theme.textTheme.bodySmall),
          if (action != null)
            Align(alignment: Alignment.centerRight, child: action!),
        ],
      ),
    );
  }
}
