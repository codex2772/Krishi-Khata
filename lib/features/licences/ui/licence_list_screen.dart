import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../l10n/app_localizations.dart';
import '../../../ui/theme/app_dimens.dart';
import '../../../ui/theme/khata_colors.dart';
import '../../../ui/widgets/status_pill.dart';
import '../data/licence_repository.dart';
import '../domain/licence.dart';
import 'licence_form_screen.dart';

/// Localized label for a licence type.
String licenceTypeLabel(AppLocalizations l10n, String type) => switch (type) {
      LicenceType.pesticide => l10n.licencePesticide,
      LicenceType.seed => l10n.licenceSeed,
      _ => l10n.licenceFertilizer,
    };

/// How long is left, in plain words.
String licenceExpiryLabel(AppLocalizations l10n, LicenceStatus s) {
  final days = s.daysLeft;
  if (days == null) return l10n.licenceNoExpiry;
  if (days < 0) return l10n.licenceExpiredDaysAgo(-days);
  return l10n.licenceExpiresInDays(days);
}

/// The colour an urgency earns. Expired and the final week get the loudest
/// token the theme has; the earlier warnings reuse the near-expiry token so
/// they read as "act soon", not "act now".
({Color fg, Color bg}) licenceTone(KhataColors khata, LicenceUrgency u) =>
    switch (u) {
      LicenceUrgency.expired || LicenceUrgency.within7 => (
          fg: khata.overdue,
          bg: khata.owedContainer
        ),
      LicenceUrgency.within30 || LicenceUrgency.within60 => (
          fg: khata.nearExpiry,
          bg: khata.nearExpiryContainer
        ),
      LicenceUrgency.ok => (fg: khata.received, bg: khata.receivedContainer),
    };

/// The shop's licences with their expiry status.
class LicenceListScreen extends StatefulWidget {
  const LicenceListScreen({super.key});

  @override
  State<LicenceListScreen> createState() => _LicenceListScreenState();
}

class _LicenceListScreenState extends State<LicenceListScreen> {
  List<LicenceStatus>? _rows;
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
    final rows = await AppScope.of(context).licences.statuses();
    if (mounted) setState(() => _rows = rows);
  }

  Future<void> _open([LicenceStatus? existing]) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => LicenceFormScreen(existing: existing?.licence),
      ),
    );
    if (saved == true) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final khata = KhataColors.of(context);
    final rows = _rows;

    return Scaffold(
      appBar: AppBar(title: Text(l10n.licencesTitle)),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('licence-add'),
        onPressed: () => _open(),
        icon: const Icon(Icons.add),
        label: Text(l10n.addLicence),
      ),
      body: rows == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: AppDimens.screenPad,
              children: [
                Text(l10n.licencesNote, style: theme.textTheme.bodySmall),
                const SizedBox(height: AppDimens.l),
                if (rows.isEmpty)
                  Text(l10n.noLicences, style: theme.textTheme.bodyMedium)
                else
                  for (final s in rows)
                    _LicenceTile(
                      status: s,
                      tone: licenceTone(khata, s.urgency),
                      onTap: () => _open(s),
                    ),
              ],
            ),
    );
  }
}

class _LicenceTile extends StatelessWidget {
  const _LicenceTile({
    required this.status,
    required this.tone,
    required this.onTap,
  });

  final LicenceStatus status;
  final ({Color fg, Color bg}) tone;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final lic = status.licence;

    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: AppDimens.rowMinHeight),
        decoration: BoxDecoration(
          border: Border(
              bottom: BorderSide(color: theme.colorScheme.outlineVariant)),
        ),
        padding: const EdgeInsets.symmetric(vertical: AppDimens.s),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${licenceTypeLabel(l10n, lic.type)} · ${lic.number}',
                    style: theme.textTheme.titleSmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    [
                      if ((lic.issuingAuthority ?? '').isNotEmpty)
                        lic.issuingAuthority!,
                      if ((lic.expiryDate ?? '').isNotEmpty) lic.expiryDate!,
                    ].join('  ·  '),
                    style: theme.textTheme.bodySmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppDimens.s),
            if (status.alerting)
              StatusPill(
                label: status.isExpired
                    ? l10n.licenceExpired
                    : licenceExpiryLabel(l10n, status),
                foreground: tone.fg,
                background: tone.bg,
              )
            else
              Text(licenceExpiryLabel(l10n, status),
                  style: theme.textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}
