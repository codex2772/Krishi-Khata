import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/config/config_keys.dart';
import '../../../core/money/money.dart';
import '../../../l10n/app_localizations.dart';
import '../../../ui/theme/app_dimens.dart';
import '../../../ui/theme/khata_colors.dart';
import '../../../ui/widgets/amount_text.dart';
import '../../../ui/widgets/grid.dart';
import '../../../ui/widgets/status_pill.dart';
import '../../dashboard/ui/dashboard_screen.dart' show ReportKind;
import '../../inventory/domain/inventory.dart';
import '../../inventory/ui/write_off_screen.dart';
import '../../khata/data/collections_repository.dart';
import '../data/reports_repository.dart';
import '../domain/reports.dart';

/// The four MVP reports (PLAN §3 bullet 5) behind one frame: pick a report,
/// pick a period, read it, export it.
///
/// Every one is a projection of data that already exists — the day book reads
/// sale/payment documents, the outstanding summary and FCO register read the
/// two append-only ledgers. No report writes anything.
class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key, this.initialReport});

  final ReportKind? initialReport;

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  late ReportKind _kind = widget.initialReport ?? ReportKind.dayBook;
  DateRange _range = DateRange.thisMonth();

  /// Rebuilt on every load; the CSV export is generated from the same data the
  /// screen is showing, so what you export is exactly what you read.
  List<List<String>> _csvRows = const [];

  @override
  void didUpdateWidget(ReportsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final requested = widget.initialReport;
    if (requested != null && requested != oldWidget.initialReport) {
      setState(() => _kind = requested);
    }
  }

  bool get _usesDateRange =>
      _kind == ReportKind.dayBook || _kind == ReportKind.fcoRegister;

  Future<void> _export() async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    if (_csvRows.isEmpty) return;
    final result = await AppScope.of(context)
        .exporter
        .writeCsv(_baseName(_kind), _csvRows);
    if (!mounted) return;
    messenger.showSnackBar(SnackBar(
      content: Text(result.ok
          ? l10n.exportedTo(result.path ?? '')
          : l10n.exportFailed(result.detail ?? '')),
    ));
  }

  static String _baseName(ReportKind kind) => switch (kind) {
        ReportKind.dayBook => 'day-book',
        ReportKind.outstanding => 'outstanding',
        ReportKind.aging => 'aging-summary',
        ReportKind.nearExpiry => 'near-expiry',
        ReportKind.fcoRegister => 'fco-stock-register',
      };

  String _title(AppLocalizations l10n, ReportKind kind) => switch (kind) {
        ReportKind.dayBook => l10n.reportDayBook,
        ReportKind.outstanding => l10n.reportOutstanding,
        ReportKind.aging => l10n.reportAging,
        ReportKind.nearExpiry => l10n.reportNearExpiry,
        ReportKind.fcoRegister => l10n.reportFcoRegister,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.navReports),
        actions: [
          TextButton.icon(
            key: const Key('reports-export'),
            onPressed: _export,
            icon: const Icon(Icons.download_outlined, size: 18),
            label: Text(l10n.exportCsv),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: AppDimens.screenPad,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SegmentedButton<ReportKind>(
                  key: const Key('reports-picker'),
                  segments: [
                    for (final k in ReportKind.values)
                      ButtonSegment(value: k, label: Text(_title(l10n, k))),
                  ],
                  selected: {_kind},
                  onSelectionChanged: (s) => setState(() => _kind = s.first),
                ),
                if (_usesDateRange) ...[
                  const SizedBox(height: AppDimens.m),
                  _RangeBar(
                    range: _range,
                    onChanged: (r) => setState(() => _range = r),
                  ),
                ],
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(child: _body(l10n)),
        ],
      ),
    );
  }

  Widget _body(AppLocalizations l10n) => switch (_kind) {
        ReportKind.dayBook => _DayBookView(
            range: _range,
            onCsv: (rows) => _csvRows = rows,
          ),
        ReportKind.outstanding => _OutstandingView(
            onCsv: (rows) => _csvRows = rows,
          ),
        ReportKind.aging => _AgingView(onCsv: (rows) => _csvRows = rows),
        ReportKind.nearExpiry => _NearExpiryView(
            onCsv: (rows) => _csvRows = rows,
          ),
        ReportKind.fcoRegister => _FcoRegisterView(
            range: _range,
            onCsv: (rows) => _csvRows = rows,
          ),
      };
}

/// Quick presets plus editable from/to. Dates are plain `YYYY-MM-DD` text, the
/// same shape they have in the database.
class _RangeBar extends StatelessWidget {
  const _RangeBar({required this.range, required this.onChanged});

  final DateRange range;
  final ValueChanged<DateRange> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Wrap(
      spacing: AppDimens.s,
      runSpacing: AppDimens.s,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ChoiceChip(
          label: Text(l10n.rangeToday),
          selected: range == DateRange.today(),
          onSelected: (_) => onChanged(DateRange.today()),
        ),
        ChoiceChip(
          label: Text(l10n.rangeLast7),
          selected: range == DateRange.lastDays(7),
          onSelected: (_) => onChanged(DateRange.lastDays(7)),
        ),
        ChoiceChip(
          label: Text(l10n.rangeThisMonth),
          selected: range == DateRange.thisMonth(),
          onSelected: (_) => onChanged(DateRange.thisMonth()),
        ),
        const SizedBox(width: AppDimens.s),
        _DateField(
          key: const Key('reports-from'),
          label: l10n.dateFrom,
          value: range.from,
          onChanged: (v) => onChanged(range.copyWith(from: v)),
        ),
        _DateField(
          key: const Key('reports-to'),
          label: l10n.dateTo,
          value: range.to,
          onChanged: (v) => onChanged(range.copyWith(to: v)),
        ),
      ],
    );
  }
}

class _DateField extends StatefulWidget {
  const _DateField({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final String value;
  final ValueChanged<String> onChanged;

  @override
  State<_DateField> createState() => _DateFieldState();
}

class _DateFieldState extends State<_DateField> {
  late final _controller = TextEditingController(text: widget.value);

  @override
  void didUpdateWidget(_DateField old) {
    super.didUpdateWidget(old);
    if (widget.value != _controller.text) _controller.text = widget.value;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 140,
      child: TextField(
        controller: _controller,
        decoration: InputDecoration(labelText: widget.label, isDense: true),
        onSubmitted: (v) {
          // Only accept a real calendar date; anything else reverts.
          if (DateTime.tryParse(v) != null) {
            widget.onChanged(v);
          } else {
            _controller.text = widget.value;
          }
        },
      ),
    );
  }
}

// --- Day book ---------------------------------------------------------------

class _DayBookView extends StatelessWidget {
  const _DayBookView({required this.range, required this.onCsv});

  final DateRange range;
  final ValueChanged<List<List<String>>> onCsv;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scope = AppScope.of(context);

    return FutureBuilder<DayBookSummary>(
      future: scope.reports.dayBook(range),
      builder: (context, snapshot) {
        final data = snapshot.data ?? DayBookSummary.empty;
        onCsv([
          [
            l10n.colDate,
            l10n.colType,
            l10n.colReference,
            l10n.colParty,
            l10n.staffColumn,
            l10n.colCash,
            l10n.colCredit,
            l10n.colTotal,
          ],
          for (final r in data.rows)
            [
              r.date,
              r.kind == DayBookKind.sale ? l10n.kindSale : l10n.kindPayment,
              r.reference,
              r.party.isEmpty ? l10n.walkInCustomer : r.party,
              r.staffName,
              Money(r.cashPaise).format(symbol: false),
              Money(r.creditPaise).format(symbol: false),
              Money(r.totalPaise).format(symbol: false),
            ],
          [
            l10n.totalsLabel,
            '',
            '',
            '',
            '',
            Money(data.cashSalesPaise).format(symbol: false),
            Money(data.creditSalesPaise).format(symbol: false),
            Money(data.totalSalesPaise).format(symbol: false),
          ],
        ]);

        if (data.rows.isEmpty) return _Empty(message: l10n.noRows);

        return Column(
          children: [
            KGridHeader(cells: [
              KHeaderCell(l10n.colDate, width: 104),
              KHeaderCell(l10n.colType, width: 84),
              KHeaderCell(l10n.colReference, width: 150),
              KHeaderCell(l10n.colParty),
              KHeaderCell(l10n.staffColumn, width: 96),
              KHeaderCell(l10n.colCash, width: 120, align: TextAlign.right),
              KHeaderCell(l10n.colCredit, width: 120, align: TextAlign.right),
            ]),
            Expanded(
              child: ListView.builder(
                itemCount: data.rows.length,
                itemBuilder: (context, i) {
                  final r = data.rows[i];
                  return KGridRow(children: [
                    kCell(Text(r.date), width: 104),
                    kCell(
                        Text(r.kind == DayBookKind.sale
                            ? l10n.kindSale
                            : l10n.kindPayment),
                        width: 84),
                    kCell(Text(r.reference, overflow: TextOverflow.ellipsis),
                        width: 150),
                    kCell(Text(r.party.isEmpty ? l10n.walkInCustomer : r.party,
                        overflow: TextOverflow.ellipsis)),
                    kCell(
                        Text(
                            r.staffName.isEmpty
                                ? l10n.attributionUnknown
                                : r.staffName,
                            overflow: TextOverflow.ellipsis),
                        width: 96),
                    kCell(
                        AmountText(Money(r.cashPaise),
                            tone: AmountTone.received),
                        width: 120,
                        align: Alignment.centerRight),
                    kCell(
                        AmountText(Money(r.creditPaise),
                            tone: r.creditPaise > 0
                                ? AmountTone.owed
                                : AmountTone.neutral),
                        width: 120,
                        align: Alignment.centerRight),
                  ]);
                },
              ),
            ),
            _TotalsBar(entries: [
              (l10n.statCashSales, Money(data.cashSalesPaise)),
              (l10n.statCreditSales, Money(data.creditSalesPaise)),
              (l10n.statCollected, Money(data.paymentsPaise)),
              (l10n.colTotal, Money(data.totalSalesPaise)),
            ]),
          ],
        );
      },
    );
  }
}

// --- Outstanding summary ----------------------------------------------------

class _OutstandingView extends StatelessWidget {
  const _OutstandingView({required this.onCsv});
  final ValueChanged<List<List<String>>> onCsv;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scope = AppScope.of(context);

    return FutureBuilder<List<OutstandingRow>>(
      future: scope.reports.outstandingSummary(),
      builder: (context, snapshot) {
        final rows = snapshot.data ?? const <OutstandingRow>[];
        final total = rows.fold<int>(0, (a, r) => a + r.outstandingPaise);

        onCsv([
          [
            l10n.colCustomer,
            l10n.colPhone,
            l10n.colVillage,
            l10n.colLastActivity,
            l10n.colOutstanding,
          ],
          for (final r in rows)
            [
              r.name,
              r.phone,
              r.village,
              r.lastActivityDate,
              Money(r.outstandingPaise).format(symbol: false),
            ],
          [l10n.totalsLabel, '', '', '', Money(total).format(symbol: false)],
        ]);

        if (rows.isEmpty) return _Empty(message: l10n.noCustomers);

        return Column(
          children: [
            KGridHeader(cells: [
              KHeaderCell(l10n.colCustomer),
              KHeaderCell(l10n.colVillage, width: 150),
              KHeaderCell(l10n.colPhone, width: 130),
              KHeaderCell(l10n.colLastActivity, width: 120),
              KHeaderCell(l10n.colOutstanding,
                  width: 140, align: TextAlign.right, rule: true),
            ]),
            Expanded(
              child: ListView.builder(
                itemCount: rows.length,
                itemBuilder: (context, i) {
                  final r = rows[i];
                  return KGridRow(children: [
                    kCell(Text(r.name, overflow: TextOverflow.ellipsis)),
                    kCell(Text(r.village, overflow: TextOverflow.ellipsis),
                        width: 150),
                    kCell(Text(r.phone), width: 130),
                    kCell(Text(r.lastActivityDate), width: 120),
                    kCell(
                        AmountText(Money(r.outstandingPaise),
                            tone: r.outstandingPaise > 0
                                ? AmountTone.owed
                                : AmountTone.received),
                        width: 140,
                        align: Alignment.centerRight,
                        rule: true),
                  ]);
                },
              ),
            ),
            _TotalsBar(entries: [(l10n.totalUdhaar, Money(total))]),
          ],
        );
      },
    );
  }
}

// --- Aging summary ----------------------------------------------------------

class _AgingView extends StatelessWidget {
  const _AgingView({required this.onCsv});

  final ValueChanged<List<List<String>>> onCsv;

  Future<AgingSummary> _load(BuildContext context) async {
    final scope = AppScope.of(context);
    final days = await scope.config.getInt(ConfigKeys.overdueAfterDays) ?? 30;
    return scope.reports.agingSummary(overdueAfterDays: days);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final khata = KhataColors.of(context);

    return FutureBuilder<AgingSummary>(
      future: _load(context),
      builder: (context, snapshot) {
        final data = snapshot.data ?? AgingSummary.empty;
        final rows = data.rows;

        onCsv([
          [
            l10n.colCustomer,
            l10n.colVillage,
            l10n.colPhone,
            l10n.bucket0to30,
            l10n.bucket31to60,
            l10n.bucket61to90,
            l10n.bucket90plus,
            l10n.advanceHeld,
            l10n.colOutstanding,
          ],
          for (final r in rows)
            [
              r.customer.name,
              r.customer.village ?? '',
              r.customer.phone ?? '',
              Money(r.aging.buckets.days0to30).format(symbol: false),
              Money(r.aging.buckets.days31to60).format(symbol: false),
              Money(r.aging.buckets.days61to90).format(symbol: false),
              Money(r.aging.buckets.days90plus).format(symbol: false),
              Money(r.aging.buckets.unappliedCreditPaise).format(symbol: false),
              Money(r.outstandingPaise).format(symbol: false),
            ],
          [
            l10n.totalsLabel,
            '',
            '',
            Money(data.buckets.days0to30).format(symbol: false),
            Money(data.buckets.days31to60).format(symbol: false),
            Money(data.buckets.days61to90).format(symbol: false),
            Money(data.buckets.days90plus).format(symbol: false),
            Money(data.buckets.unappliedCreditPaise).format(symbol: false),
            Money(data.totalOutstandingPaise).format(symbol: false),
          ],
        ]);

        if (rows.isEmpty) return _Empty(message: l10n.noCustomers);

        return Column(
          children: [
            KGridHeader(cells: [
              KHeaderCell(l10n.colCustomer),
              KHeaderCell(l10n.bucket0to30, width: 118, align: TextAlign.right),
              KHeaderCell(l10n.bucket31to60,
                  width: 118, align: TextAlign.right),
              KHeaderCell(l10n.bucket61to90,
                  width: 118, align: TextAlign.right),
              KHeaderCell(l10n.bucket90plus,
                  width: 118, align: TextAlign.right),
              KHeaderCell(l10n.colOutstanding,
                  width: 140, align: TextAlign.right, rule: true),
            ]),
            Expanded(
              child: ListView.builder(
                itemCount: rows.length,
                itemBuilder: (context, i) {
                  final r = rows[i];
                  final b = r.aging.buckets;
                  return KGridRow(children: [
                    kCell(
                        Text(r.customer.name, overflow: TextOverflow.ellipsis)),
                    kCell(Text(Money(b.days0to30).format(symbol: false)),
                        width: 118, align: Alignment.centerRight),
                    kCell(Text(Money(b.days31to60).format(symbol: false)),
                        width: 118, align: Alignment.centerRight),
                    kCell(Text(Money(b.days61to90).format(symbol: false)),
                        width: 118, align: Alignment.centerRight),
                    kCell(
                      Text(
                        Money(b.days90plus).format(symbol: false),
                        // The oldest bucket is the one that costs a shop money;
                        // it gets the loudest token when it is not empty.
                        style: b.days90plus > 0
                            ? theme.textTheme.bodyMedium
                                ?.copyWith(color: khata.overdue)
                            : null,
                      ),
                      width: 118,
                      align: Alignment.centerRight,
                    ),
                    kCell(
                      AmountText(Money(r.outstandingPaise),
                          tone: r.outstandingPaise > 0
                              ? AmountTone.owed
                              : AmountTone.received),
                      width: 140,
                      align: Alignment.centerRight,
                      rule: true,
                    ),
                  ]);
                },
              ),
            ),
            _TotalsBar(entries: [
              (l10n.bucket0to30, Money(data.buckets.days0to30)),
              (l10n.bucket31to60, Money(data.buckets.days31to60)),
              (l10n.bucket61to90, Money(data.buckets.days61to90)),
              (l10n.bucket90plus, Money(data.buckets.days90plus)),
              (l10n.totalUdhaar, Money(data.totalOutstandingPaise)),
            ]),
          ],
        );
      },
    );
  }
}

// --- Near expiry ------------------------------------------------------------

class _NearExpiryView extends StatefulWidget {
  const _NearExpiryView({required this.onCsv});
  final ValueChanged<List<List<String>>> onCsv;

  @override
  State<_NearExpiryView> createState() => _NearExpiryViewState();
}

class _NearExpiryViewState extends State<_NearExpiryView> {
  int _reload = 0;

  ValueChanged<List<List<String>>> get onCsv => widget.onCsv;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scope = AppScope.of(context);
    final khata = KhataColors.of(context);

    return FutureBuilder<List<NearExpiryRow>>(
      key: ValueKey(_reload),
      future: scope.reports.nearExpiry(),
      builder: (context, snapshot) {
        final rows = snapshot.data ?? const <NearExpiryRow>[];

        onCsv([
          [
            l10n.colProduct,
            l10n.colBatch,
            l10n.colExpiry,
            l10n.colStock,
            l10n.colUnit,
            l10n.colStatus,
          ],
          for (final r in rows)
            [
              r.productName,
              r.batchNumber,
              r.expiryDate,
              r.stock.format(),
              r.unit,
              r.isExpired
                  ? l10n.expiredDaysAgo(-r.daysToExpiry)
                  : l10n.expiresInDays(r.daysToExpiry),
            ],
        ]);

        if (rows.isEmpty) return _Empty(message: l10n.noNearExpiry);

        return Column(
          children: [
            KGridHeader(cells: [
              KHeaderCell(l10n.colProduct),
              KHeaderCell(l10n.colBatch, width: 150),
              KHeaderCell(l10n.colExpiry, width: 120),
              KHeaderCell(l10n.colStatus, width: 170),
              KHeaderCell(l10n.colStock, width: 130, align: TextAlign.right),
              const KHeaderCell('', width: 130),
            ]),
            Expanded(
              child: ListView.builder(
                itemCount: rows.length,
                itemBuilder: (context, i) {
                  final r = rows[i];
                  return KGridRow(children: [
                    kCell(Text(r.productName, overflow: TextOverflow.ellipsis)),
                    kCell(Text(r.batchNumber, overflow: TextOverflow.ellipsis),
                        width: 150),
                    kCell(Text(r.expiryDate), width: 120),
                    kCell(
                      Align(
                        alignment: Alignment.centerLeft,
                        child: StatusPill(
                          label: r.isExpired
                              ? l10n.expiredDaysAgo(-r.daysToExpiry)
                              : l10n.expiresInDays(r.daysToExpiry),
                          foreground:
                              r.isExpired ? khata.overdue : khata.nearExpiry,
                          background: khata.nearExpiryContainer,
                        ),
                      ),
                      width: 170,
                    ),
                    kCell(Text('${r.stock.format()} ${r.unit}'),
                        width: 130, align: Alignment.centerRight),
                    // The write-off action lives where the problem is seen.
                    kCell(
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          key: Key('near-expiry-writeoff-${r.batchId}'),
                          onPressed: () async {
                            final done = await Navigator.of(context)
                                .push<bool>(MaterialPageRoute(
                              builder: (_) => WriteOffScreen(
                                productId: r.productId,
                                productName: r.productName,
                                unit: r.unit,
                                batchId: r.batchId,
                                batchNumber: r.batchNumber,
                                reason: WriteOffReason.expired,
                              ),
                            ));
                            if (done == true && mounted) {
                              setState(() => _reload++);
                            }
                          },
                          child: Text(l10n.writeOffAction),
                        ),
                      ),
                      width: 130,
                    ),
                  ]);
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

// --- FCO stock register -----------------------------------------------------

class _FcoRegisterView extends StatelessWidget {
  const _FcoRegisterView({required this.range, required this.onCsv});

  final DateRange range;
  final ValueChanged<List<List<String>>> onCsv;

  Future<(FcoRegisterFormat, List<FcoRegisterRow>)> _load(
      BuildContext context) async {
    final scope = AppScope.of(context);
    final config = scope.config;
    final format = FcoRegisterFormat(
      groupByBatch: await config.getBool(ConfigKeys.fcoGroupByBatch) ?? true,
      showExpiry: await config.getBool(ConfigKeys.fcoShowExpiry) ?? true,
      showSupplier: await config.getBool(ConfigKeys.fcoShowSupplier) ?? false,
      showOpening: await config.getBool(ConfigKeys.fcoShowOpening) ?? true,
      title: await config.getString(ConfigKeys.fcoTitle) ?? '',
    );
    final rows = await scope.reports.fcoRegister(range, format: format);
    return (format, rows);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);

    return FutureBuilder<(FcoRegisterFormat, List<FcoRegisterRow>)>(
      future: _load(context),
      builder: (context, snapshot) {
        final format = snapshot.data?.$1 ?? const FcoRegisterFormat();
        final rows = snapshot.data?.$2 ?? const <FcoRegisterRow>[];
        final heading =
            format.title.isEmpty ? l10n.fcoRegisterDefaultTitle : format.title;

        onCsv([
          [heading, '${range.from} — ${range.to}'],
          const [],
          [
            l10n.colProduct,
            if (format.groupByBatch) l10n.colBatch,
            if (format.showExpiry) l10n.colExpiry,
            if (format.showSupplier) l10n.colSupplier,
            l10n.colUnit,
            if (format.showOpening) l10n.colOpening,
            l10n.colReceipts,
            l10n.colIssues,
            l10n.colClosing,
          ],
          for (final r in rows)
            [
              r.productName,
              if (format.groupByBatch) r.batchNumber,
              if (format.showExpiry) r.expiryDate,
              if (format.showSupplier) r.supplierName,
              r.unit,
              if (format.showOpening) r.opening.format(),
              r.receipts.format(),
              r.issues.format(),
              r.closing.format(),
            ],
        ]);

        if (rows.isEmpty) return _Empty(message: l10n.noRows);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppDimens.m, AppDimens.s, AppDimens.m, AppDimens.s),
              child: Text('$heading  ·  ${range.from} — ${range.to}',
                  style: theme.textTheme.labelSmall),
            ),
            KGridHeader(cells: [
              KHeaderCell(l10n.colProduct),
              if (format.groupByBatch) KHeaderCell(l10n.colBatch, width: 130),
              if (format.showExpiry) KHeaderCell(l10n.colExpiry, width: 110),
              if (format.showSupplier)
                KHeaderCell(l10n.colSupplier, width: 140),
              if (format.showOpening)
                // 130, not 110: the Hindi title is the single word
                // "प्रारंभिक", which has no break opportunity, so wrapping
                // cannot save it the way it saves the two-word titles.
                KHeaderCell(l10n.colOpening,
                    width: 130, align: TextAlign.right),
              KHeaderCell(l10n.colReceipts, width: 110, align: TextAlign.right),
              KHeaderCell(l10n.colIssues, width: 110, align: TextAlign.right),
              KHeaderCell(l10n.colClosing,
                  width: 120, align: TextAlign.right, rule: true),
            ]),
            Expanded(
              child: ListView.builder(
                itemCount: rows.length,
                itemBuilder: (context, i) {
                  final r = rows[i];
                  return KGridRow(children: [
                    kCell(Text(r.productName, overflow: TextOverflow.ellipsis)),
                    if (format.groupByBatch)
                      kCell(
                          Text(r.batchNumber, overflow: TextOverflow.ellipsis),
                          width: 130),
                    if (format.showExpiry)
                      kCell(Text(r.expiryDate), width: 110),
                    if (format.showSupplier)
                      kCell(
                          Text(r.supplierName, overflow: TextOverflow.ellipsis),
                          width: 140),
                    if (format.showOpening)
                      kCell(Text('${r.opening.format()} ${r.unit}'),
                          width: 130, align: Alignment.centerRight),
                    kCell(Text(r.receipts.format()),
                        width: 110, align: Alignment.centerRight),
                    kCell(Text(r.issues.format()),
                        width: 110, align: Alignment.centerRight),
                    kCell(
                        Text('${r.closing.format()} ${r.unit}',
                            style: theme.textTheme.bodyMedium
                                ?.copyWith(fontWeight: FontWeight.w600)),
                        width: 120,
                        align: Alignment.centerRight,
                        rule: true),
                  ]);
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

// --- Shared bits ------------------------------------------------------------

class _TotalsBar extends StatelessWidget {
  const _TotalsBar({required this.entries});
  final List<(String, Money)> entries;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: AppDimens.m, vertical: AppDimens.s),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        border: Border(top: BorderSide(color: theme.colorScheme.outline)),
      ),
      child: Wrap(
        spacing: AppDimens.xl,
        runSpacing: AppDimens.s,
        alignment: WrapAlignment.end,
        children: [
          for (final (label, amount) in entries)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(label, style: theme.textTheme.labelSmall),
                const SizedBox(width: AppDimens.s),
                AmountText(amount, style: theme.textTheme.titleSmall),
              ],
            ),
        ],
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(AppDimens.xl),
          child: Text(message, style: Theme.of(context).textTheme.bodySmall),
        ),
      );
}
