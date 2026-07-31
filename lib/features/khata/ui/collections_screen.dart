import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/config/config_keys.dart';
import '../../../core/money/money.dart';
import '../../../core/platform/link_launcher.dart';
import '../../../core/util/time.dart';
import '../../../l10n/app_localizations.dart';
import '../../../ui/theme/app_dimens.dart';
import '../../../ui/theme/khata_colors.dart';
import '../../../ui/widgets/amount_text.dart';
import '../../../ui/widgets/status_pill.dart';
import '../../billing/output/whatsapp_share.dart';
import '../data/collections_repository.dart';
import 'customer_statement_screen.dart';
import 'followup_editor.dart';

/// "Call these today": who to chase, in the order to chase them.
///
/// Every number here is derived from `ledger_entries` by the FIFO allocation in
/// `domain/aging.dart` — nothing about ageing is stored (docs/DECISIONS.md §18).
class CollectionsScreen extends StatefulWidget {
  const CollectionsScreen({super.key, this.refreshToken = 0});

  final int refreshToken;

  @override
  State<CollectionsScreen> createState() => _CollectionsScreenState();
}

class _CollectionsScreenState extends State<CollectionsScreen> {
  List<CollectionRow>? _rows;
  String _query = '';
  bool _loaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_loaded) {
      _loaded = true;
      _load();
    }
  }

  @override
  void didUpdateWidget(CollectionsScreen old) {
    super.didUpdateWidget(old);
    if (widget.refreshToken != old.refreshToken) _load();
  }

  Future<void> _load() async {
    final scope = AppScope.of(context);
    final days = await scope.config.getInt(ConfigKeys.overdueAfterDays) ?? 30;
    final rows = await scope.collections
        .collectionsList(overdueAfterDays: days, query: _query);
    if (mounted) setState(() => _rows = rows);
  }

  Future<void> _call(CollectionRow row) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final phone = (row.customer.phone ?? '').trim();
    if (phone.isEmpty) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.noPhoneForCustomer)));
      return;
    }
    final ok = await const LinkLauncher().open(Uri.parse('tel:$phone'));
    if (!ok) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.callFailed)));
    }
  }

  Future<void> _whatsapp(CollectionRow row) async {
    final l10n = AppLocalizations.of(context);
    final scope = AppScope.of(context);
    final messenger = ScaffoldMessenger.of(context);

    final template =
        await scope.config.getString(ConfigKeys.reminderTemplate) ?? '';
    final message = template
        .replaceAll(ReminderTokens.name, row.customer.name)
        .replaceAll(ReminderTokens.amount, Money(row.overduePaise).format());
    final uri = WhatsAppShare.uri(phone: row.customer.phone, message: message);

    if (!mounted) return;
    messenger.showSnackBar(SnackBar(content: Text(l10n.reminderNote)));
    if (!await const LinkLauncher().open(uri) && mounted) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.shareFailed)));
    }
  }

  Future<void> _editFollowUp(CollectionRow row) async {
    final saved = await showFollowUpEditor(context, row);
    if (saved == true) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final rows = _rows;
    final today = todayDate();

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.collectionsTitle),
        actions: [
          IconButton(
            key: const Key('collections-refresh'),
            tooltip: l10n.refresh,
            icon: const Icon(Icons.refresh),
            onPressed: _load,
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
                AppDimens.m, AppDimens.m, AppDimens.m, AppDimens.s),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search, size: 18),
                    hintText: l10n.searchCustomerHint,
                  ),
                  onChanged: (v) {
                    _query = v;
                    _load();
                  },
                ),
                const SizedBox(height: AppDimens.s),
                Text(l10n.collectionsHint, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: rows == null
                ? const Center(child: CircularProgressIndicator())
                : rows.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(AppDimens.xl),
                          child: Text(l10n.collectionsEmpty,
                              style: theme.textTheme.bodyMedium),
                        ),
                      )
                    : ListView.builder(
                        itemCount: rows.length,
                        itemBuilder: (context, i) => _CollectionTile(
                          row: rows[i],
                          today: today,
                          onCall: () => _call(rows[i]),
                          onWhatsApp: () => _whatsapp(rows[i]),
                          onFollowUp: () => _editFollowUp(rows[i]),
                          onOpen: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => CustomerStatementScreen(
                                  customer: rows[i].customer),
                            ),
                          ),
                        ),
                      ),
          ),
        ],
      ),
    );
  }
}

class _CollectionTile extends StatelessWidget {
  const _CollectionTile({
    required this.row,
    required this.today,
    required this.onCall,
    required this.onWhatsApp,
    required this.onFollowUp,
    required this.onOpen,
  });

  final CollectionRow row;
  final String today;
  final VoidCallback onCall;
  final VoidCallback onWhatsApp;
  final VoidCallback onFollowUp;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final khata = KhataColors.of(context);
    final broken = row.promiseBroken(today);

    return Container(
      decoration: BoxDecoration(
        border:
            Border(bottom: BorderSide(color: theme.colorScheme.outlineVariant)),
      ),
      padding: const EdgeInsets.symmetric(
          horizontal: AppDimens.m, vertical: AppDimens.s),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: InkWell(
              onTap: onOpen,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(row.customer.name,
                            style: theme.textTheme.titleSmall,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis),
                      ),
                      if (broken) ...[
                        const SizedBox(width: AppDimens.s),
                        StatusPill(
                          label: l10n.promiseBroken,
                          foreground: khata.overdue,
                          background: khata.owedContainer,
                        ),
                      ],
                    ],
                  ),
                  Text(
                    [
                      if ((row.customer.village ?? '').isNotEmpty)
                        row.customer.village!,
                      l10n.agingOldest(row.oldestOpenAgeDays),
                      if (row.hasPromise)
                        '${l10n.promiseToPay}: ${row.followup!.promiseDate}',
                    ].join('  ·  '),
                    style: theme.textTheme.bodySmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: AppDimens.s),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              AmountText(
                Money(row.overduePaise),
                tone: AmountTone.owed,
                style: theme.textTheme.titleMedium,
              ),
              Text(l10n.overdueLabel, style: theme.textTheme.labelSmall),
            ],
          ),
          const SizedBox(width: AppDimens.s),
          IconButton(
            key: Key('collections-call-${row.customer.id}'),
            tooltip: l10n.callAction,
            icon: const Icon(Icons.phone_outlined),
            onPressed: onCall,
          ),
          IconButton(
            key: Key('collections-whatsapp-${row.customer.id}'),
            tooltip: l10n.sendReminder,
            icon: const Icon(Icons.chat_outlined),
            onPressed: onWhatsApp,
          ),
          IconButton(
            key: Key('collections-followup-${row.customer.id}'),
            tooltip: l10n.followUpTitle,
            icon: Icon(row.hasPromise
                ? Icons.event_available_outlined
                : Icons.event_note_outlined),
            onPressed: onFollowUp,
          ),
        ],
      ),
    );
  }
}
